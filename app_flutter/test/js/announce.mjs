// Runs the website's js/announce.js on the cases from stdin and prints the
// answers, so test/announcement_delete_test.dart can check app and website agree.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const A = await import(path.join(here, '../../../js/announce.js'));
const cases = JSON.parse(readFileSync(0, 'utf8'));
process.stdout.write(JSON.stringify({
  errors: cases.errors.map((e) => A.broadcastDeleteError(e)),
  without: cases.without.map((c) => A.withoutAnnouncement(c.list, c.id).map((a) => a.id)),
  sql: A.ANNOUNCEMENT_DELETE_SQL,
}));
