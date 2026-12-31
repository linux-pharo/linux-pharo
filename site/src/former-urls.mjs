// Keeps addresses from before a move working: for every page of the site,
// writes a small page under the former path prefix that forwards to the
// page's present address, keeping the `#fragment`.

import { existsSync, mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

function forwardingPage(path, url) {
	return `<!doctype html>
<meta charset="utf-8">
<title>Moved</title>
<link rel="canonical" href="${url}">
<meta name="robots" content="noindex">
<script>location.replace(${JSON.stringify(path)} + location.search + location.hash)</script>
<meta http-equiv="refresh" content="0; url=${path}">
<a href="${path}">This page has moved.</a>
`;
}

/** Astro integration. `formerBase` is the old prefix, such as `/docs`. */
export function formerUrls({ site, base, formerBase }) {
	return {
		name: 'former-urls',
		hooks: {
			'astro:build:done': ({ dir, pages, logger }) => {
				const dist = fileURLToPath(dir);
				const out = join(dist, formerBase);
				// Only what is served as a directory with an index.html; the
				// "not found" page is 404.html and has no address of its own.
				const paths = pages
					.map(({ pathname }) => pathname)
					.filter((path) => existsSync(join(dist, path, 'index.html')));
				for (const path of paths) {
					const to = encodeURI(`${base}/${path}`);
					mkdirSync(join(out, path), { recursive: true });
					writeFileSync(join(out, path, 'index.html'), forwardingPage(to, site + to));
				}
				logger.info(`Wrote ${paths.length} forwarding pages under ${formerBase}/`);
			},
		},
	};
}
