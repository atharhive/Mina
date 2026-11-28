# Deploying MINA on AWS

One `t3.small` (one core, one thread, 2 GB) in `ap-southeast-2` behind CloudFront. Both scripts
create resources that cost money. They need the AWS CLI v2 (signed in) and `jq`.

```bash
deploy/aws-provision.sh <alert email>     # budget, bucket, secret, role, firewall, server, alarms
                                          # (without an email, all but the budget)
deploy/aws-cdn.sh cert <domain>           # then add the printed DNS record
deploy/aws-cdn.sh dist <domain>           # then add the printed CNAME
```

The commit to deploy must be pushed: the instance clones the public repository.

## Without CloudFront

A new account may be refused with "must be verified before you can add new CloudFront
resources" until AWS Support verifies it. Until then, `deploy/tls-proxy.sh <domain>`, run on the
server, serves HTTPS from the machine itself (nginx, Let's Encrypt): point the domain's A record
at the server's address and open ports 80 and 443 in its security group. TLS then costs the one
small CPU, and nothing is cached near the reader.
`deploy/aws-ipv6.sh` also gives the server an IPv6 address (no charge), for networks that reach
it better that way: run it, then add the printed address as the domain's AAAA record.

## After the first build

The instance is launched with unlimited CPU credits so that the build is not throttled (some
accounts are refused this). Switch
it to `standard`, which cannot add charges:

```bash
aws ec2 modify-instance-credit-specification --region ap-southeast-2 \
  --instance-credit-specifications InstanceId=<id>,CpuCredits=standard
```

## Operating it

Shell: `aws ssm start-session --region ap-southeast-2 --target <id>`. No SSH port is open.

```bash
systemctl status mina; tail -f /var/log/mina/server.log
sudo systemctl start mina-backup; journalctl -u mina-backup      # back up now
# a responder token (the secret stays on the server)
sudo bash -c 'set -a; . /etc/mina/secret.env; /opt/mina/bin/mina-admin token --sub 100 --role responder --regions 1 --ttl 86400'
# update to a newer commit
cd /opt/mina-src && sudo git fetch && sudo git checkout <commit> &&
  sudo -H MINA_REGION=ap-southeast-2 MINA_BUCKET=<bucket> MINA_SECRET_PARAM=/mina/secret deploy/server-setup.sh
```

Restoring a backup: `tools/restore.sh`; read its header first.

## Taking it down

Terminate the instance, release the Elastic IP, disable and then delete the distribution, empty
and delete the bucket, delete the certificate, the alarms, the dashboard, the log groups, the
parameter, the role and the budget.
