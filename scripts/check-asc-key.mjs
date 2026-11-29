// Checks the App Store Connect secrets before the long build, and says in plain words which one
// is wrong. Never prints the secret values themselves.
import { createPrivateKey, sign } from "node:crypto";

const id = (process.env.ASC_KEY_ID || "").trim();
const issuer = (process.env.ASC_ISSUER_ID || "").trim();
const p8 = (process.env.ASC_KEY_P8 || "").trim();
const team = (process.env.APPLE_TEAM_ID || "").trim();
const bundle = process.argv[2] || "app.pocketfolio.ios";

const problems = [];
if (!/^[A-Z0-9]{10}$/.test(id)) problems.push(`ASC_KEY_ID should be 10 capital letters and digits (it has ${id.length} characters).`);
if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(issuer)) problems.push(`ASC_ISSUER_ID should look like 69a6de7e-xxxx-xxxx-xxxx-xxxxxxxxxxxx (it has ${issuer.length} characters${/^[A-Z0-9]{10}$/.test(issuer) ? " and looks like a key ID: the two may be swapped" : ""}).`);
if (!/^[A-Z0-9]{10}$/.test(team)) problems.push(`APPLE_TEAM_ID should be 10 capital letters and digits (it has ${team.length} characters).`);
if (!p8.includes("BEGIN PRIVATE KEY") || !p8.includes("END PRIVATE KEY")) problems.push("ASC_KEY_P8 must be the whole .p8 file, including the -----BEGIN PRIVATE KEY----- and -----END PRIVATE KEY----- lines.");

let key = null;
try { key = createPrivateKey(p8); } catch (e) { problems.push("ASC_KEY_P8 isn't a readable key file (" + e.message + ")."); }

function report() {
  for (const p of problems) console.log(`::error title=App Store Connect secret::${p}`);
  process.exit(problems.length ? 1 : 0);
}
if (problems.length || !key) report();

const b64 = (o) => Buffer.from(typeof o === "string" ? o : JSON.stringify(o)).toString("base64url");
const now = Math.floor(Date.now() / 1000);
const head = b64({ alg: "ES256", kid: id, typ: "JWT" });
const body = b64({ iss: issuer, iat: now, exp: now + 600, aud: "appstoreconnect-v1" });
const sig = sign("sha256", Buffer.from(`${head}.${body}`), { key, dsaEncoding: "ieee-p1363" }).toString("base64url");
const token = `${head}.${body}.${sig}`;

let res;
try {
  res = await fetch(`https://api.appstoreconnect.apple.com/v1/apps?filter[bundleId]=${encodeURIComponent(bundle)}&fields[apps]=name,bundleId`, { headers: { Authorization: `Bearer ${token}` } });
} catch (e) {
  console.log(`::warning title=App Store Connect::Couldn't reach App Store Connect to check the key (${e.cause?.code || e.message}); carrying on.`);
  process.exit(0);
}
if (res.status === 401) {
  problems.push("Apple rejected the key (401). The key ID, issuer ID and .p8 file don't belong together: copy all three from the same key in App Store Connect → Users and Access → Integrations → App Store Connect API (a Team key, not an Individual key).");
} else if (res.status === 403) {
  problems.push("The key works but isn't allowed to do this (403). Give it the App Manager or Admin role.");
} else if (!res.ok) {
  problems.push(`App Store Connect answered ${res.status}; try again later.`);
} else {
  const data = await res.json();
  if (!data.data || !data.data.length) problems.push(`The key works, but there's no app in App Store Connect with the bundle ID ${bundle}. Create it under Apps → + New App.`);
  else console.log(`App Store Connect key works; found the app "${data.data[0].attributes.name}".`);
}
report();
