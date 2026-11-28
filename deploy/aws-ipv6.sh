#!/usr/bin/env bash
# Gives the server an IPv6 address, for networks that reach it better that way. No AWS charge.
# Only for the HTTPS-on-the-server set-up (deploy/tls-proxy.sh). Safe to rerun.
#
#   deploy/aws-ipv6.sh
#
# Adds an Amazon IPv6 block to the default VPC and to the server's subnet, a route to the
# internet gateway, one address on the server, and ports 80 and 443 over IPv6. Prints the
# address for the domain's AAAA record. Env: AWS_REGION (ap-southeast-2).
set -euo pipefail
[ $# = 0 ] || { sed -n '2,9p' "$0"; exit 2; }
export AWS_REGION="${AWS_REGION:-ap-southeast-2}" AWS_PAGER=
q() { aws ec2 "$@" --output text; }

read -r ID VPC SUBNET ENI < <(q describe-instances --filters Name=tag:Name,Values=mina-server Name=instance-state-name,Values=running \
  --query 'Reservations[0].Instances[0].[InstanceId,VpcId,SubnetId,NetworkInterfaces[0].NetworkInterfaceId]')
[ "$ID" != None ] || { echo "no running server" >&2; exit 1; }

vpc_block() { q describe-vpcs --vpc-ids "$VPC" --query "Vpcs[0].Ipv6CidrBlockAssociationSet[?Ipv6CidrBlockState.State=='associated']|[0].Ipv6CidrBlock"; }
if [ "$(vpc_block)" = None ]; then
  q associate-vpc-cidr-block --vpc-id "$VPC" --amazon-provided-ipv6-cidr-block >/dev/null
  for _ in $(seq 60); do [ "$(vpc_block)" != None ] && break; sleep 3; done
fi
BLOCK=$(vpc_block); [ "$BLOCK" != None ] || { echo "the VPC got no IPv6 block" >&2; exit 1; }

subnet_block() { q describe-subnets --subnet-ids "$SUBNET" --query "Subnets[0].Ipv6CidrBlockAssociationSet[?Ipv6CidrBlockState.State=='associated']|[0].Ipv6CidrBlock"; }
if [ "$(subnet_block)" = None ]; then
  # the first /64 of the VPC's /56
  q associate-subnet-cidr-block --subnet-id "$SUBNET" --ipv6-cidr-block "${BLOCK%/56}/64" >/dev/null
  for _ in $(seq 60); do [ "$(subnet_block)" != None ] && break; sleep 3; done
fi

IGW=$(q describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$VPC" --query 'InternetGateways[0].InternetGatewayId')
TABLE=$(q describe-route-tables --filters "Name=association.subnet-id,Values=$SUBNET" --query 'RouteTables[0].RouteTableId')
[ "$TABLE" != None ] || TABLE=$(q describe-route-tables --filters "Name=vpc-id,Values=$VPC" Name=association.main,Values=true --query 'RouteTables[0].RouteTableId')
[ "$(q describe-route-tables --route-table-ids "$TABLE" --query "RouteTables[0].Routes[?DestinationIpv6CidrBlock=='::/0']|[0].GatewayId")" != None ] ||
  q create-route --route-table-id "$TABLE" --destination-ipv6-cidr-block ::/0 --gateway-id "$IGW" >/dev/null

address() { q describe-network-interfaces --network-interface-ids "$ENI" --query 'NetworkInterfaces[0].Ipv6Addresses[0].Ipv6Address'; }
[ "$(address)" != None ] || q assign-ipv6-addresses --network-interface-id "$ENI" --ipv6-address-count 1 >/dev/null

SG=$(q describe-security-groups --filters Name=group-name,Values=mina-server "Name=vpc-id,Values=$VPC" --query 'SecurityGroups[0].GroupId')
for port in 80 443; do
  open=$(q describe-security-groups --group-ids "$SG" --query "length(SecurityGroups[0].IpPermissions[?FromPort==\`$port\`].Ipv6Ranges[] | [?CidrIpv6=='::/0'])")
  [ "$open" != 0 ] || q authorize-security-group-ingress --group-id "$SG" \
    --ip-permissions "IpProtocol=tcp,FromPort=$port,ToPort=$port,Ipv6Ranges=[{CidrIpv6=::/0,Description=public-web}]" >/dev/null
done

echo "server IPv6 address: $(address)"
echo "On the server: check 'ip -6 addr' shows it, and rerun deploy/tls-proxy.sh <domain>."
