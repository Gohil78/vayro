#!/usr/bin/env node
// One source for "What's new": CHANGELOG.md.
//   node scripts/gen-whats-new.mjs          → writes the files below
//   node scripts/gen-whats-new.mjs --check  → exits 1 when they are out of date (CI)
// Writes:
//   app_flutter/assets/whats_new.json  — the app's "What's new" sheet after an update
//   README.md                          — the section between the WHATS-NEW markers
// The GitHub release body is cut from the same CHANGELOG.md section by the
// workflow, so the app, the release and the README always say the same thing.
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const LATEST_IN_README = 8;

/** CHANGELOG.md → [{version, date, items: [..], gu}] newest first. */
export function parseChangelog(md) {
  const out = [];
  let cur = null;
  for (const raw of md.replace(/\r\n/g, '\n').split('\n')) {
    const line = raw.trimEnd();
    const h = /^## (\d+\.\d+\.\d+)(?:\s+[—-]\s+(\S+))?/.exec(line);
    if (h) { cur = { version: h[1], date: h[2] || null, items: [], gu: null }; out.push(cur); continue; }
    if (!cur) continue;
    if (/^## /.test(line)) { cur = null; continue; }
    const li = /^\s*[-*]\s+(.*)$/.exec(line);
    if (li) { cur.items.push(li[1].replace(/\*\*/g, '').trim()); continue; }
    const gu = /^ગુજરાતી:\s*(.*)$/.exec(line.trim());
    if (gu) cur.gu = gu[1].trim();
  }
  return out;
}

export function readmeSection(entries) {
  const lines = ['<!-- WHATS-NEW:START (generated from CHANGELOG.md by scripts/gen-whats-new.mjs) -->', '## What\'s new', ''];
  for (const e of entries.slice(0, LATEST_IN_README)) {
    lines.push(`### ${e.version}${e.date ? ' — ' + e.date : ''}`, '');
    for (const it of e.items) lines.push(`- ${it}`);
    if (e.gu) lines.push('', `ગુજરાતી: ${e.gu}`);
    lines.push('');
  }
  lines.push('Older versions: [CHANGELOG.md](CHANGELOG.md).', '<!-- WHATS-NEW:END -->');
  return lines.join('\n');
}

export function withReadme(readme, section) {
  const a = readme.indexOf('<!-- WHATS-NEW:START');
  const b = readme.indexOf('<!-- WHATS-NEW:END -->');
  if (a >= 0 && b > a) return readme.slice(0, a) + section + readme.slice(b + '<!-- WHATS-NEW:END -->'.length);
  // First run: right after the title block (before the first "## ").
  const i = readme.indexOf('\n## ');
  return i < 0 ? readme + '\n\n' + section + '\n' : readme.slice(0, i + 1) + section + '\n\n' + readme.slice(i + 1);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const entries = parseChangelog(readFileSync(path.join(root, 'CHANGELOG.md'), 'utf8'));
  const json = JSON.stringify({ generated_from: 'CHANGELOG.md', versions: entries.slice(0, 20) }, null, 1) + '\n';
  const readmePath = path.join(root, 'README.md');
  const jsonPath = path.join(root, 'app_flutter/assets/whats_new.json');
  const readme = readFileSync(readmePath, 'utf8');
  const newReadme = withReadme(readme, readmeSection(entries));
  if (process.argv.includes('--check')) {
    let old = '';
    try { old = readFileSync(jsonPath, 'utf8'); } catch {}
    const bad = [old !== json && 'app_flutter/assets/whats_new.json', newReadme !== readme && 'README.md'].filter(Boolean);
    if (bad.length) { console.error(`Out of date: ${bad.join(', ')}. Run: node scripts/gen-whats-new.mjs`); process.exit(1); }
    console.log('What\'s new files are up to date.');
  } else {
    writeFileSync(jsonPath, json);
    writeFileSync(readmePath, newReadme);
    console.log(`Wrote ${entries.length} versions (newest ${entries[0]?.version}).`);
  }
}
