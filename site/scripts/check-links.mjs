#!/usr/bin/env node
// Checks the internal links of the built site: every link that stays on the
// site must lead to a file that was built, and a `#fragment` must be the id
// of an element on the target page. Exits with 1 if any link is broken.
//
//   node scripts/check-links.mjs [dist] [--base /linux-pharo]

import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, posix, relative, resolve } from 'node:path';
import { base as projectBase } from '../project.mjs';

const args = process.argv.slice(2);
if (args.includes('--help')) {
	console.log('usage: node scripts/check-links.mjs [dist] [--base /path]');
	process.exit(0);
}
const baseAt = args.indexOf('--base');
const base = (baseAt === -1 ? projectBase : args.splice(baseAt, 2)[1]).replace(/\/$/, '');
const dist = resolve(args[0] ?? 'dist');
if (!existsSync(dist)) {
	console.error(`${dist} does not exist; build the site first`);
	process.exit(2);
}

const htmlFiles = (dir) =>
	readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
		const path = join(dir, entry.name);
		if (entry.isDirectory()) return htmlFiles(path);
		return entry.name.endsWith('.html') ? [path] : [];
	});

const decodeEntities = (text) =>
	text.replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#39;|&#x27;/g, "'");

const idsByFile = new Map();
function idsOf(file) {
	if (!idsByFile.has(file)) {
		const html = readFileSync(file, 'utf8');
		idsByFile.set(file, new Set([...html.matchAll(/\sid="([^"]*)"/g)].map((m) => decodeEntities(m[1]))));
	}
	return idsByFile.get(file);
}

/** The built file a site path is served from, or undefined. */
function builtFile(path) {
	const onDisk = join(dist, decodeURIComponent(path));
	const candidates = path.endsWith('/') ? [join(onDisk, 'index.html')] : [onDisk, `${onDisk}.html`, join(onDisk, 'index.html')];
	return candidates.find((candidate) => existsSync(candidate) && statSync(candidate).isFile());
}

const broken = [];
let checked = 0;
const pages = htmlFiles(dist);
for (const page of pages) {
	const html = readFileSync(page, 'utf8');
	// The page's own URL path, to resolve relative links against.
	const own = `${base}/${relative(dist, page).split('\\').join('/')}`.replace(/index\.html$/, '');
	const links = new Set([...html.matchAll(/<(?:a|link|script|img)\b[^>]*?\s(?:href|src)="([^"]*)"/g)].map((m) => decodeEntities(m[1])));
	for (const link of links) {
		if (/^([a-z][a-z0-9+.-]*:|\/\/)/i.test(link)) continue;
		checked += 1;
		const [pathAndQuery, fragment] = link.split('#');
		const path = pathAndQuery.split('?')[0];
		const target = path === '' ? own : path.startsWith('/') ? path : posix.resolve(posix.dirname(`${own}x`), path) + (path.endsWith('/') ? '/' : '');
		const from = relative(dist, page);
		if (target !== base && !target.startsWith(`${base}/`)) {
			broken.push({ from, link, why: `outside ${base}/` });
			continue;
		}
		const file = builtFile(target.slice(base.length) || '/');
		if (!file) {
			broken.push({ from, link, why: 'no such page or file' });
		} else if (fragment && file.endsWith('.html') && !idsOf(file).has(decodeURIComponent(fragment))) {
			broken.push({ from, link, why: 'no such anchor on the target page' });
		}
	}
}

console.log(`${pages.length} pages, ${checked} internal links, ${broken.length} broken`);
for (const { from, link, why } of broken) console.log(`  ${from}: ${link} (${why})`);
process.exit(broken.length ? 1 : 0);
