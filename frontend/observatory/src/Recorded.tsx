import { VERIFIED } from "@mina/shared";
import awsReport from "../../../bench/reports/aws-steps.jsonl?raw";
import { one, whole } from "./format";

interface AwsRun { date: string; users: number; durability: string; hold_s: number; nominal_rps: number; achieved_rps: number; errors_in_hold: number; open_conns_min_in_hold: number; p50_ms_worst: number; p99_ms_worst: number; server_cpu_pct: number; server_peak_mb: number }
/** The runs that pass: no errors, and every connection open for the whole measured period. */
const aws = awsReport.trim().split("\n").map((line) => JSON.parse(line) as AwsRun)
  .filter((r) => r.errors_in_hold === 0 && r.open_conns_min_in_hold === r.users);

function Table({ name, headers, rows }: { name: string; headers: string[]; rows: Array<{ key: string; cells: string[] }> }) {
  return (
    <div className="overflow-x-auto">
      <table aria-label={name} className="w-full text-sm">
        <thead>
          <tr className="text-left text-muted">{headers.map((h) => <th key={h} className="border-b border-line py-1 pr-3 font-normal">{h}</th>)}</tr>
        </thead>
        <tbody>
          {rows.map((r) => <tr key={r.key} className="border-b border-line">{r.cells.map((v, i) => <td key={i} className="py-1 pr-3">{v}</td>)}</tr>)}
        </tbody>
      </table>
    </div>
  );
}

export function Recorded() {
  return (
    <section aria-label="Recorded benchmarks" className="space-y-2">
      <h2 className="border-b border-ink pb-1 font-semibold">Recorded benchmarks <span className="font-normal text-wait">· not live</span></h2>
      <h3 className="pt-2 text-sm font-semibold">On AWS</h3>
      <p className="text-sm text-muted">28–30 November 2026, Sydney. One server: t3.small limited to one thread, 2 GB. Load from two machines in the same data centre, about 0.1 request/s per user, no TLS. The runs of 200,000 users and more used extra memory settings on the server.</p>
      <Table name="On AWS" headers={["Users", "Disk sync", "Hold", "Requests/s of offered", "Errors", "p50 ms", "p99 ms", "CPU %", "Server peak MB"]}
        rows={aws.map((r) => ({ key: r.date, cells: [whole(r.users), r.durability, `${r.hold_s} s`, `${whole(r.achieved_rps)} of ${whole(r.nominal_rps)}`, whole(r.errors_in_hold),
          one(r.p50_ms_worst), whole(r.p99_ms_worst), one(r.server_cpu_pct), whole(r.server_peak_mb)] }))} />
      <p className="text-sm text-muted"><b>full</b>: every commit synced to disk before the answer. <b>normal</b>: not each commit, so a power cut can lose recently acknowledged events. 300,000 users was not sustained: all connected, and the server ran out of memory seconds later. Three runs whose delays came from the load generator are left out (bench/reports/aws/README.md).</p>
    </section>
  );
}

export function Proved() {
  return (
    <section aria-label="Proved in Lean" className="space-y-2">
      <h2 className="border-b border-ink pb-1 font-semibold">Proved in Lean</h2>
      <p className="text-sm text-muted">Theorems about a model of the event store, checked by the Lean kernel at build time. They are about the model, not the C: the C is tested against SQL.</p>
      <ul className="grid gap-x-6 text-sm md:grid-cols-2">
        {VERIFIED.map((t) => (
          <li key={t.name} className="border-b border-line py-2"><code className="text-trace">{t.name}</code><p>{t.statement}</p></li>
        ))}
      </ul>
    </section>
  );
}
