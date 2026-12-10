// runshore-cloud-deploy-confirm-v1: one check for every Deploy on a cloud scope (AWS, Azure, GCP).
// The user must type the cloud's name (AWS, AZURE or GCP, any case) before anything is deployed.
// Local scopes are not asked. Destroy keeps its own yes/no confirm.
const CLOUD_NAMES = { aws: "AWS", azure: "AZURE", gcp: "GCP" };

export function cloudWord(scope) {
  return CLOUD_NAMES[String(scope || "").toLowerCase()] || null;
}

// what: short description, e.g. "Deploy the platform" or "Deploy PostgreSQL".
// ask/tell are injectable for tests; the UI uses window.prompt and window.alert.
export function confirmCloudDeploy(scope, what, ask = (m) => window.prompt(m), tell = (m) => window.alert(m)) {
  const word = cloudWord(scope);
  if (!word) return true;
  const typed = ask(
    `${what} on ${word}?\n\nThis creates real ${word} resources, which cost money.\n\nType ${word} to continue.`
  );
  if (typed === null) return false; // Cancel
  if (String(typed).trim().toUpperCase() === word) return true;
  tell(`Not deployed. Type ${word} to deploy on ${word}.`);
  return false;
}
