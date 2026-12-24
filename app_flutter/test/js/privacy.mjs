// Runs the website's js/privacy.js rules on the cases from stdin and prints the
// answers, so test/privacy_interop_test.dart can check the app and the website agree.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const P = await import(path.join(here, '../../../js/privacy.js'));
const cases = JSON.parse(readFileSync(0, 'utf8'));
const out = {
  hidden: cases.hidden.map((c) => P.detailsHidden({ me: c.me, p: c.p, isSupported: c.supported, directChat: c.directChat, requests: c.requests })),
  reach: cases.reach.map((r) => P.parseReach(r)),
  missing: cases.missing.map((m) => P.serverMissing(new Error(m))),
  incoming: P.incoming(cases.me, cases.all).map((r) => r.id),
  sent: P.sent(cases.me, cases.all).map((r) => r.id),
  supported: cases.supported.map((p) => P.supported(p)),
  privErr: cases.privErr.map((e) => P.isPrivateAccountError(new Error(e))),
  friendly: cases.friendly.map((e) => P.friendlyError(new Error(e))),
  people: cases.people.map(([row, old]) => P.peopleRow(row, old)),
};
process.stdout.write(JSON.stringify(out));
