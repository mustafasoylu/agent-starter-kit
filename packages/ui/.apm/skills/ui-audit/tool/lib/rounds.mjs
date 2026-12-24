// The report folder and the fix-loop count.
import fs from 'node:fs';
import path from 'node:path';
import { UsageError } from './report.mjs';

export const MAX_ROUNDS = 4; // the first audit plus three audit-fix rounds

export function previousRound(out) {
  try {
    const last = JSON.parse(fs.readFileSync(path.join(out, 'audit.json'), 'utf8'));
    return { round: Number(last.round) || 0, status: last.status };
  } catch { return { round: 0, status: null }; }
}

export function writeReport(out, report) {
  const tmp = path.join(out, `audit.json.${process.pid}.tmp`);
  fs.writeFileSync(tmp, `${JSON.stringify(report, null, 1)}\n`, { flag: 'wx' });
  fs.renameSync(tmp, path.join(out, 'audit.json'));
}

// An audited repo can commit a link where the report goes, and the audits run outside the
// sandbox: nothing is written through one. Every folder below the current one is checked;
// elsewhere, the folder asked for.
export function refuseLinks(dir) {
  const here = process.cwd();
  const under = (p) => { const r = path.relative(here, p); return r !== '' && r !== '..' && !r.startsWith(`..${path.sep}`) && !path.isAbsolute(r); };
  for (let p = dir; ; p = path.dirname(p)) {
    if (fs.lstatSync(p, { throwIfNoEntry: false })?.isSymbolicLink()) throw new UsageError(`${p} is a symbolic link; give --out a real folder`);
    if (!under(path.dirname(p))) return;
  }
}

// The output folder ignores itself, so screenshots of real data are never committed.
export function ignoreFolder(out) {
  // 'wx' creates or fails: it never follows a link, a dangling one included.
  try { fs.writeFileSync(path.join(out, '.gitignore'), '*\n', { flag: 'wx' }); } catch (e) { if (e.code !== 'EEXIST') throw e; }
}
