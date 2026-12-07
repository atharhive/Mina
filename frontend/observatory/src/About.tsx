/** The head and foot of the static copy, in the look of the banner (assets/images/banner.svg). */
const serif = "font-['Georgia',serif] italic";

const STEPS = [
  { title: "Report offline", lines: "Saved on the phone first. Sent when the network returns." },
  { title: "One small server", lines: "C on Linux io_uring and SQLite. 1 vCPU and 2 GB of memory." },
  { title: "Help responds", lines: "Responders see the report and answer it." },
];

const FIGURES = [
  { value: "250,000", label: "simulated users for 5 minutes, not every write synced to disk" },
  { value: "200,000", label: "simulated users for 3 minutes, every write synced to disk" },
];

export function Masthead() {
  return (
    <header className="dots flex items-center gap-4 border-b-2 border-ink py-5">
      <img src={`${import.meta.env.BASE_URL}icon.svg`} alt="MINA logo" className="size-14" />
      <h1 className="text-4xl font-bold tracking-[0.12em]">MINA</h1>
    </header>
  );
}

export function About() {
  return (
    <section aria-label="About" className="space-y-6">
      <div className="max-w-2xl space-y-3">
        <p className={`${serif} text-3xl text-alarm`}>Infrastructure for when infrastructure fails.</p>
        <p>MINA is an experiment: can one small server do the work of many, if we use maths to remove the work it does not need to do? The server's application is described in Lean 4 and generated into C. The first app built on it helps people report emergencies, even when the network is down.</p>
        <p><a className="press inline-block bg-ink px-4 py-3 font-semibold text-paper hover:bg-muted" href="https://github.com/atharhive/Mina">Read the code on GitHub</a></p>
        <p className="text-sm text-muted">No server is running behind this page: the figures below are recordings. MINA is a research project and not a replacement for official emergency services.</p>
      </div>
      <ol aria-label="How it works" className="grid gap-5 md:grid-cols-3">
        {STEPS.map((step, i) => {
          const server = i === 1;
          return (
            <li key={step.title} className={`border border-ink p-5 shadow-[6px_6px_0_rgb(31_27_22/0.1)] ${server ? "bg-ink text-paper" : "bg-card"}`}>
              <p className={`${serif} text-right text-3xl ${server ? "text-line" : "text-alarm"}`}>{i + 1}</p>
              <h2 className="text-xl font-bold">{step.title}</h2>
              <p className={`text-sm ${server ? "text-line" : "text-muted"}`}>{step.lines}</p>
            </li>
          );
        })}
      </ol>
      <ul aria-label="Measured" className="grid gap-x-8 gap-y-3 border-y border-ink py-4 md:grid-cols-2">
        {FIGURES.map((f) => (
          <li key={f.value} className="flex items-baseline gap-3">
            <span className="text-4xl font-bold text-alarm">{f.value}</span>
            <span className="text-sm text-muted">{f.label}</span>
          </li>
        ))}
      </ul>
    </section>
  );
}

export function Foot() {
  return (
    <footer className="dots border-t-2 border-ink py-6 text-center">
      <p className={`${serif} text-lg`}>Built with <span className="not-italic">❤️</span> by Athar</p>
      <p className="text-sm text-muted">
        <a className="underline" href="https://github.com/atharhive/Mina/tree/main/docs">Docs</a> · <a className="underline" href="https://github.com/atharhive/Mina/blob/main/LICENSE">MIT licence</a> · <a className="underline" href={`${import.meta.env.BASE_URL}THIRD-PARTY-LICENSES.txt`}>Third-party licences</a>
      </p>
    </footer>
  );
}
