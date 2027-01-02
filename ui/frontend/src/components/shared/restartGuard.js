// Restart App: say which jobs a restart would cut off, before asking.
// The backend enforces the same rule (POST /api/v1/admin/reset-stack answers 409).

export function jobLines(jobs) {
  return jobs.map((job) => `  • ${job.summary || job.name}`).join("\n");
}

export function restartQuestion(jobs, note = "") {
  const scope =
    "This stops in-flight RunShore operations (tests, restores and workloads) and restarts the application (frontend, proxy and backend). Kubernetes, containerd and persistent database storage are not restarted or destroyed.";
  if (!jobs.length) return `${note}${scope} Continue?`;
  const one = jobs.length === 1;
  return (
    `${one ? "A job is" : `${jobs.length} jobs are`} still running:\n\n${jobLines(jobs)}\n\n` +
    `Restarting now will cut ${one ? "it" : "them"} off part-way.\n\n${scope}\n\nRestart anyway?`
  );
}
