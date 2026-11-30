/** How the server works, one topic per block, for reading without a token. The figures are the
 * recorded ones of bench/reports/aws-steps.jsonl and docs/; nothing here is live. */
import type { ReactNode } from "react";
import awsReport from "../../../bench/reports/aws-steps.jsonl?raw";
import { one, whole } from "./format";

interface Step { users: number; errors_in_hold: number; open_conns_min_in_hold: number; server_cpu_pct: number; server_peak_mb: number; durability: string }
const steps = awsReport.trim().split("\n").map((l) => JSON.parse(l) as Step).filter((r) => r.errors_in_hold === 0 && r.open_conns_min_in_hold === r.users);

export const TOPICS: ReadonlyArray<[string, string]> = [
  ["request", "Request"], ["proof", "Proof"], ["thread", "One thread"], ["commit", "Commit"], ["quiet", "Nothing new"],
  ["load", "Load"], ["up", "Staying up"], ["fixes", "Fixes"], ["reuse", "Reuse"],
];

function Topic({ id, number, title, lead, children }: { id: string; number: number; title: string; lead: string; children: ReactNode }) {
  return (
    <article id={id} className="scroll-mt-4 border border-line bg-card p-5">
      <p className="text-sm font-bold text-alarm">{String(number).padStart(2, "0")}</p>
      <h3 className="text-2xl font-bold tracking-tight">{title}</h3>
      <p className="mt-1 mb-4 text-base text-muted">{lead}</p>
      {children}
    </article>
  );
}

type Tone = "plain" | "key" | "proof" | "faded";
const TONE: Record<Tone, string> = {
  plain: "border-line bg-paper", key: "border-alarm bg-paper", proof: "border-safe bg-paper", faded: "border-line bg-paper text-muted line-through decoration-1",
};
function Box({ title, note, tone = "plain" }: { title: string; note?: string; tone?: Tone }) {
  return (
    <div className={`min-w-32 flex-1 border-2 px-3 py-2 text-center ${TONE[tone]}`}>
      <p className="font-semibold">{title}</p>
      {note && <p className="text-sm text-muted">{note}</p>}
    </div>
  );
}
/** Boxes in order, with arrows between them; they wrap on a narrow screen. */
function Flow({ items }: { items: Array<{ title: string; note?: string; tone?: Tone }> }) {
  return (
    <ol className="flex flex-wrap items-stretch gap-y-2">
      {items.map((item, i) => (
        <li key={item.title} className="flex flex-1 items-center">
          {i > 0 && <span aria-hidden="true" className="px-2 text-xl font-bold text-alarm">→</span>}
          <div className="flex flex-1 self-stretch"><Box {...item} /></div>
        </li>
      ))}
    </ol>
  );
}

/** One bar for each recorded run that passed. */
function Bars({ label, value, max, text }: { label: string; value: (s: Step) => number; max: number; text: (s: Step) => string }) {
  const row = 30;
  return (
    <svg viewBox={`0 0 520 ${steps.length * row + 26}`} role="img" aria-label={`${label} at each number of users`} className="w-full">
      <text x="0" y="14" className="fill-ink text-sm font-bold">{label}</text>
      {steps.map((s, i) => (
        <g key={`${s.users}-${s.durability}`} transform={`translate(0 ${26 + i * row})`}>
          <text x="70" y="15" textAnchor="end" className="fill-muted text-xs">{whole(s.users)}</text>
          <rect x="80" y="3" height="18" width="340" className="fill-paper stroke-line" />
          <rect x="80" y="3" height="18" width={Math.max(2, (value(s) / max) * 340)} className={s.users >= 200_000 ? "fill-alarm" : "fill-trace"} />
          <text x="428" y="16" className="fill-ink text-xs font-bold">{text(s)}</text>
        </g>
      ))}
    </svg>
  );
}

export function Explain() {
  return (
    <section aria-label="How it works" className="space-y-5">
      <h2 className="border-b border-ink pb-1 font-semibold">How it works <span className="font-normal text-muted">· the production server, topic by topic</span></h2>

      <Topic id="request" number={1} title="The life of a request" lead="From a phone to an answer, in one native C program.">
        <Flow items={[
          { title: "Phone", note: "saves first, then sends" }, { title: "HTTPS", note: "nginx on the live server" },
          { title: "io_uring", note: "the kernel hands over bytes" }, { title: "Check", note: "parse, token, limits", tone: "key" },
          { title: "Batch", note: "one transaction", tone: "key" }, { title: "SQLite", note: "read or write" },
          { title: "Answer", note: "sent after the batch ends" },
        ]} />
      </Topic>

      <Topic id="proof" number={2} title="Prove it, then skip it" lead="Lean 4 proves, on a model of the database, that a shortcut gives the same answer as the SQL query.">
        <div className="space-y-3">
          <p className="text-sm font-semibold text-muted">The usual path</p>
          <Flow items={[{ title: "Request" }, { title: "SQL planner", tone: "faded" }, { title: "Query engine", tone: "faded" }, { title: "B-tree" }]} />
          <p className="text-sm font-semibold text-safe">MINA’s synchronisation path</p>
          <Flow items={[{ title: "Request" }, { title: "Proven plan", note: "walk the index", tone: "proof" }, { title: "B-tree" }]} />
          <p className="border-l-4 border-safe bg-paper px-3 py-2 text-lg"><code>syncPlan_eq</code>: for every database that keeps its invariant, <b>plan = SQL query</b>.</p>
          <p className="text-sm text-muted">The proof is about the model. The C is tested against real SQL; it is not itself proved.</p>
        </div>
      </Topic>

      <Topic id="thread" number={3} title="One thread, many connections" lead="No thread per user. One loop asks the kernel which connections have something to say.">
        <div className="grid grid-cols-5 gap-2 sm:grid-cols-10">
          {Array.from({ length: 10 }, (_, i) => <div key={i} className="border-2 border-trace bg-paper py-3 text-center text-sm font-semibold">ring {i + 1}</div>)}
        </div>
        <p aria-hidden="true" className="py-1 text-center text-2xl font-bold text-alarm">↓</p>
        <Box title="one thread" note="multishot accept and receive · 1,024 shared 2 KB buffers per ring · no memory set aside for idle users" tone="key" />
      </Topic>

      <Topic id="commit" number={4} title="Many requests, one commit" lead="Writing to disk is slow, so requests that arrive together share one transaction.">
        <Flow items={[
          { title: "Requests", note: "● ● ● ● ● ● arriving" }, { title: "Wait 250 µs", note: "only when traffic is light" },
          { title: "One transaction", note: "reads first, then writes", tone: "key" }, { title: "Synced to disk", note: "on the live server", tone: "key" },
          { title: "All answers", note: "only now" },
        ]} />
        <p className="mt-3 text-sm text-muted">A second thread tidies the write log, so the request thread does not stop for it.</p>
      </Topic>

      <Topic id="quiet" number={5} title="Nothing new? Almost no work" lead="Most phones only ask whether anything changed.">
        <Flow items={[{ title: "“Anything after #812?”" }, { title: "Compare", note: "with the newest number in memory", tone: "key" }]} />
        <div className="mt-3 grid gap-3 sm:grid-cols-2">
          <Box title="Nothing newer" note="answer at once; the tables are not read" tone="proof" />
          <Box title="Something newer" note="walk the index from the cursor and send only that" />
        </div>
        <p className="mt-3 text-lg"><b className="text-alarm">47 to 83×</b> faster than SQL for this step when there is nothing new <span className="text-sm text-muted">(the read step alone, development laptop; the whole server gains much less)</span></p>
      </Topic>

      <Topic id="load" number={6} title="How the load grows" lead="Recorded on one AWS t3.small limited to 1 vCPU and 2 GB, simulated users, no errors in any bar shown.">
        <div className="grid gap-6 lg:grid-cols-2">
          <Bars label="Server CPU" value={(s) => s.server_cpu_pct} max={100} text={(s) => `${one(s.server_cpu_pct)} %`} />
          <Bars label="Server memory, peak" value={(s) => s.server_peak_mb} max={1906} text={(s) => `${whole(s.server_peak_mb)} MB`} />
        </div>
        <p className="mt-3 text-sm text-muted">The 250,000 run did not sync every commit to disk; the others did. At 300,000 every user connected, then the connections’ kernel memory (about 1.5 GB) filled the machine.</p>
      </Topic>

      <Topic id="up" number={7} title="Built to stay up" lead="What surrounds the server in production.">
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
          <Box title="Restarts itself" note="systemd starts it again if it stops" />
          <Box title="Hardware recovery" note="CloudWatch alarm" />
          <Box title="Nightly backups" note="checked, then sent to S3" />
          <Box title="Safe saving" note="on disk before the answer" />
          <Box title="HTTPS" note="renews its certificate" />
          <Box title="No SSH port" note="shell through AWS Systems Manager" />
          <Box title="Bounded queues" note="limits on size, rate and idle time" />
          <Box title="Cost alerts" note="AWS Budgets" />
        </div>
      </Topic>

      <Topic id="fixes" number={8} title="What broke, and the fix" lead="Found by running it for real.">
        <div className="grid gap-3 lg:grid-cols-3">
          <Box title="Killed at 242,000 users" note="The system kernel held about 400 MB for a restart feature. Switched it off." tone="key" />
          <Box title="Answers seemed to take 6 s" note="The load generator was running out of ports. Gave it more addresses: 0.43 s." tone="key" />
          <Box title="A restore could lose data" note="Two in one second reused a file name. Each copy now has its own." tone="key" />
        </div>
      </Topic>

      <Topic id="reuse" number={9} title="Build your own on it" lead="For apps where many people keep checking for updates: notices, status, alerts, queues.">
        <div className="grid gap-3 md:grid-cols-2">
          <div className="border-2 border-safe bg-paper p-3">
            <p className="font-bold text-safe">Keep</p>
            <ul className="list-disc pl-5"><li>runtime: io_uring, HTTP, JSON, tokens, SQLite</li><li>the Lean-to-C generator</li><li>testing generated C against SQL</li></ul>
          </div>
          <div className="border-2 border-alarm bg-paper p-3">
            <p className="font-bold text-alarm">Write your own</p>
            <ul className="list-disc pl-5"><li>data, rules and queries in Lean</li><li>the model and its theorems</li><li>request handlers, tests, load workload</li></ul>
          </div>
        </div>
        <p className="mt-3 text-sm text-muted">Guide: docs/REUSING.md. Licence: AGPL-3.0. Each application must measure its own capacity.</p>
      </Topic>
    </section>
  );
}
