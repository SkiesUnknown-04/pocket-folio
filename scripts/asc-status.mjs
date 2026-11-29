// Read-only: reports what App Store Connect says about the app's TestFlight builds and tester groups.
// Prints GitHub annotations so the results show on the workflow run. Changes nothing.
import { createPrivateKey, sign } from "node:crypto";

const id = (process.env.ASC_KEY_ID || "").trim();
const issuer = (process.env.ASC_ISSUER_ID || "").trim();
const p8 = (process.env.ASC_KEY_P8 || "").trim();
const bundle = process.argv[2] || "app.pocketfolio.ios";

const b64 = (o) => Buffer.from(typeof o === "string" ? o : JSON.stringify(o)).toString("base64url");
const now = Math.floor(Date.now() / 1000);
const head = b64({ alg: "ES256", kid: id, typ: "JWT" });
const body = b64({ iss: issuer, iat: now, exp: now + 900, aud: "appstoreconnect-v1" });
const sig = sign("sha256", Buffer.from(`${head}.${body}`), { key: createPrivateKey(p8), dsaEncoding: "ieee-p1363" }).toString("base64url");
const token = `${head}.${body}.${sig}`;

async function get(path) {
  const res = await fetch(`https://api.appstoreconnect.apple.com${path}`, { headers: { Authorization: `Bearer ${token}` } });
  if (!res.ok) throw new Error(`${path} → ${res.status} ${(await res.text()).slice(0, 300)}`);
  return res.json();
}
const note = (title, msg) => console.log(`::notice title=${title}::${msg}`);

try {
  const apps = await get(`/v1/apps?filter[bundleId]=${encodeURIComponent(bundle)}&fields[apps]=name,bundleId`);
  if (!apps.data.length) { note("App", `No app with bundle ID ${bundle}`); process.exit(0); }
  const app = apps.data[0];
  note("App", `${app.attributes.name} (${bundle})`);

  const builds = await get(`/v1/builds?filter[app]=${app.id}&sort=-uploadedDate&limit=10&include=preReleaseVersion,buildBetaDetail&fields[builds]=version,processingState,uploadedDate,expired,usesNonExemptEncryption,preReleaseVersion,buildBetaDetail&fields[preReleaseVersions]=version&fields[buildBetaDetails]=internalBuildState,externalBuildState,autoNotifyEnabled`);
  const included = builds.included || [];
  const find = (type, rid) => included.find((x) => x.type === type && x.id === rid);
  if (!builds.data.length) note("Builds", "None yet (uploads can take a few minutes to appear).");
  for (const b of builds.data) {
    const pre = find("preReleaseVersions", b.relationships?.preReleaseVersion?.data?.id);
    const beta = find("buildBetaDetails", b.relationships?.buildBetaDetail?.data?.id);
    note(`Build ${pre?.attributes?.version ?? "?"} (${b.attributes.version})`,
      `processing=${b.attributes.processingState} internal=${beta?.attributes?.internalBuildState ?? "?"} expired=${b.attributes.expired} encryption=${b.attributes.usesNonExemptEncryption} uploaded=${b.attributes.uploadedDate}`);
  }

  const groups = await get(`/v1/apps/${app.id}/betaGroups?fields[betaGroups]=name,isInternalGroup,hasAccessToAllBuilds&limit=50`);
  if (!groups.data.length) note("Tester groups", "None. Builds only reach the TestFlight app once you're in a tester group for this app.");
  for (const g of groups.data) {
    const testers = await get(`/v1/betaGroups/${g.id}/betaTesters?limit=50&fields[betaTesters]=firstName`);
    const gb = await get(`/v1/betaGroups/${g.id}/builds?limit=50&fields[builds]=version`);
    note(`Group ${g.attributes.name}`,
      `internal=${g.attributes.isInternalGroup} allBuilds=${g.attributes.hasAccessToAllBuilds} testers=${testers.data.length} builds=${gb.data.length}`);
  }
} catch (e) {
  console.log(`::warning title=App Store Connect::${String(e.message).replace(/\n/g, " ")}`);
}
