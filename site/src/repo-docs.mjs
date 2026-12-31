// Reads README.md and docs/**/*.md straight from the repository and turns
// them into Starlight pages. Nothing is copied, and the Markdown needs no
// front matter:
//
// - the page title is the first `# Heading` of the file;
// - relative links to other Markdown files become links to their pages, so
//   the same link works on GitHub and on the site;
// - relative links to anything else in the repository go to GitHub;
// - the sidebar follows the directory tree.

import { spawnSync } from 'node:child_process';
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, posix, relative } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { base, branch, repository } from '../project.mjs';

const repoRoot = fileURLToPath(new URL('../../', import.meta.url));
const docsDir = 'docs';
// A `# Heading` on the first line that is not blank.
const firstHeading = /^\s*# +([^\n]+?)[ \t]*(?:\n|$)/;

/** Page id (its path on the site) for a repository-relative Markdown path. */
function pageId(file) {
	if (file === 'README.md') return 'index';
	return file
		.slice(docsDir.length + 1)
		.replace(/(^|\/)README\.md$/, '')
		.replace(/\.md$/, '')
		.toLowerCase();
}

/** Title text without inline Markdown. */
function plainText(markdown) {
	return markdown.replace(/\[([^\]]*)\]\([^)]*\)/g, '$1').replace(/[`*]/g, '');
}

function markdownFiles(dir) {
	return readdirSync(join(repoRoot, dir), { withFileTypes: true })
		.sort((a, b) => a.name.localeCompare(b.name))
		.flatMap((entry) => {
			const path = posix.join(dir, entry.name);
			if (entry.isDirectory()) return markdownFiles(path);
			return entry.name.endsWith('.md') ? [path] : [];
		});
}

/** Every Markdown file that becomes a page: `{ file, id, title, text }`. */
export function listPages() {
	const pages = ['README.md', ...markdownFiles(docsDir)].map((file) => {
		const text = readFileSync(join(repoRoot, file), 'utf8');
		const heading = text.match(firstHeading);
		const title = heading ? plainText(heading[1]) : posix.basename(file, '.md');
		return { file, id: pageId(file), title, text };
	});
	const seen = new Map();
	for (const page of pages) {
		if (seen.has(page.id)) {
			throw new Error(`${page.file} and ${seen.get(page.id)} would both be served at "${page.id}"`);
		}
		seen.set(page.id, page.file);
	}
	return pages;
}

/**
 * Date of the newest commit that touched each source file, from `git log`.
 * Empty when git or the history is not available.
 */
function lastCommitDates() {
	const log = spawnSync('git', ['log', '--format=%x00%cI', '--name-only', '--', 'README.md', docsDir], {
		cwd: repoRoot,
		encoding: 'utf8',
		maxBuffer: 64 * 1024 * 1024,
	});
	const dates = new Map();
	if (log.status !== 0) return dates;
	for (const commit of log.stdout.split('\0').slice(1)) {
		const [date, ...files] = commit.split('\n').filter(Boolean);
		for (const file of files) if (!dates.has(file)) dates.set(file, new Date(date));
	}
	return dates;
}

/** Site URL of a page. */
function pageUrl(page) {
	return page.id === 'index' ? `${base}/` : `${base}/${page.id}/`;
}

/**
 * Where a relative link found in `from` (a repository-relative Markdown
 * path) should point on the site. Links that resolve to nothing are left
 * alone, so that the link check reports them.
 */
function resolveLink(href, from, pagesByFile) {
	if (/^([a-z][a-z0-9+.-]*:|\/|#)/i.test(href)) return href;
	const [path, ...rest] = href.split('#');
	const hash = rest.length ? `#${rest.join('#')}` : '';
	const target = posix.normalize(posix.join(posix.dirname(from), decodeURI(path)));
	if (target.startsWith('..')) return href;
	const page = pagesByFile.get(target) ?? pagesByFile.get(posix.join(target, 'README.md'));
	if (page) return pageUrl(page) + hash;
	const onDisk = join(repoRoot, target);
	if (!existsSync(onDisk)) return href;
	const kind = statSync(onDisk).isDirectory() ? 'tree' : 'blob';
	return `${repository}/${kind}/${branch}/${target.replace(/\/$/, '')}${hash}`;
}

function rewriteLinks(html, from, pagesByFile) {
	return html.replace(
		/(<a\b[^>]*?\shref=")([^"]*)(")/g,
		(_, before, href, after) =>
			before + resolveLink(href.replace(/&amp;/g, '&'), from, pagesByFile).replace(/&/g, '&amp;') + after,
	);
}

/**
 * Content loader for the Starlight `docs` collection. `extra` maps a
 * repository-relative path to additional front matter for that page, or to
 * a function that makes it from the page (`{ file, id, title, text }`).
 */
export function repoDocsLoader({ extra = {} } = {}) {
	return {
		name: 'repo-docs-loader',
		async load({ store, parseData, renderMarkdown, generateDigest, watcher, config, logger }) {
			const siteRoot = fileURLToPath(config.root);
			async function sync() {
				const pages = listPages();
				const pagesByFile = new Map(pages.map((page) => [page.file, page]));
				const dates = lastCommitDates();
				store.clear();
				for (const page of pages) {
					const path = join(repoRoot, page.file);
					// The title is shown by the page layout; take it out of the body.
					const body = page.text.replace(firstHeading, '\n');
					const rendered = await renderMarkdown(body, { fileURL: pathToFileURL(path) });
					rendered.html = rewriteLinks(rendered.html, page.file, pagesByFile);
					const more = extra[page.file];
					const data = await parseData({
						id: page.id,
						data: {
							title: page.title,
							editUrl: `${repository}/edit/${branch}/${page.file}`,
							...(dates.has(page.file) ? { lastUpdated: dates.get(page.file) } : {}),
							...(typeof more === 'function' ? more(page) : more),
						},
						filePath: path,
					});
					store.set({
						id: page.id,
						data,
						body,
						filePath: relative(siteRoot, path).split('\\').join('/'),
						digest: generateDigest(page.text),
						rendered,
						assetImports: rendered.metadata?.imagePaths,
					});
				}
				logger.info(`Loaded ${pages.length} pages from the repository`);
			}
			await sync();

			if (!watcher) return;
			const sources = [join(repoRoot, 'README.md'), join(repoRoot, docsDir)];
			watcher.add(sources);
			watcher.on('all', (_event, path) => {
				if (path.endsWith('.md') && sources.some((source) => path.startsWith(source))) {
					sync().catch((error) => logger.error(error.message));
				}
			});
		},
	};
}

/**
 * Order of the pages of one directory: first as its README.md lists them
 * (a link at the start of a table row or of a list item), then the rest
 * alphabetically.
 */
function listedOrder(dir, pagesByFile) {
	const readme = pagesByFile.get(posix.join(dir, 'README.md'));
	if (!readme) return [];
	const rowLink = /^\s*(?:\||[-*+]|\d+\.)\s*\[[^\]]*\]\(([^)#\s]+)/gm;
	return [...readme.text.matchAll(rowLink)].map((match) => match[1].replace(/\/(README\.md)?$/, ''));
}

/**
 * Starlight sidebar built from the directory tree under docs/. `first`
 * names the top-level entries (file names without `.md`, or directory
 * names) that come before the others.
 */
export function sidebar({ first = [], overview = 'Overview', index = 'Index' } = {}) {
	const pages = listPages();
	const pagesByFile = new Map(pages.map((page) => [page.file, page]));

	function entries(dir, order) {
		const names = new Set();
		for (const { file } of pages) {
			if (!file.startsWith(`${dir}/`)) continue;
			const name = file.slice(dir.length + 1).split('/')[0];
			if (name !== 'README.md') names.add(name);
		}
		const rank = (name) => {
			const at = order.findIndex((listed) => listed === name || listed === name.replace(/\.md$/, ''));
			return at === -1 ? order.length : at;
		};
		return [...names]
			.sort((a, b) => rank(a) - rank(b) || a.localeCompare(b))
			.map((name) => {
				const path = posix.join(dir, name);
				const page = pagesByFile.get(path);
				if (page) return page.id;
				const readme = pagesByFile.get(posix.join(path, 'README.md'));
				return {
					label: readme?.title ?? name.charAt(0).toUpperCase() + name.slice(1),
					items: [
						...(readme ? [{ label: index, slug: readme.id }] : []),
						...entries(path, listedOrder(path, pagesByFile)),
					],
				};
			});
	}

	return [{ label: overview, link: '/' }, ...entries(docsDir, first)];
}
