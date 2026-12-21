// Private development builds only. Rotate the import credential on a fresh checkout.
import { readFileSync, writeFileSync, mkdtempSync, rmSync, existsSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { execFileSync } from "node:child_process";
import { join } from "node:path";
import { tmpdir } from "node:os";

const key = process.env.OPENAI_API_KEY || process.env.OPENAI_KEY;
if (!key) throw new Error("Supply OPENAI_API_KEY or OPENAI_KEY in the environment.");
const access = new URL("../../rerun/AnalysisAccess.plist", import.meta.url);
const token = existsSync(access) ? readFileSync(access, "utf8").match(/<string>([a-f0-9]{64})<\/string>/)?.[1]
  : randomBytes(32).toString("hex");
if (!token) throw new Error("Invalid development access file.");
const directory = mkdtempSync(join(tmpdir(), "rerun-deploy-"));
try {
  const secrets = join(directory, "secrets.json");
  writeFileSync(secrets, JSON.stringify({
    OPENAI_API_KEY: key, IMPORT_TOKEN: token, ELEVENLABS_API_KEY: process.env.ELEVENLABS_API_KEY
  }), { mode: 0o600 });
  const { OPENAI_KEY, OPENAI_API_KEY, ELEVENLABS_API_KEY, ...env } = process.env;
  execFileSync("../node_modules/.bin/wrangler", [
    "deploy", "--profile", "rerun", "--keep-vars", "--secrets-file", secrets
  ], { cwd: import.meta.dirname, stdio: "inherit", env });
  writeFileSync(access, '<plist version="1.0"><dict><key>Access</key><string>' + token + '</string></dict></plist>', { mode: 0o600 });
} finally {
  rmSync(directory, { recursive: true, force: true });
}
