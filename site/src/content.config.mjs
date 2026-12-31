import { defineCollection } from 'astro:content';
import { docsSchema } from '@astrojs/starlight/schema';
import { repoDocsLoader } from './repo-docs.mjs';

const escapeHtml = (text) => text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

/**
 * Front matter for the top page, which is the repository's README.md. If
 * its "Status" section opens with a sentence in bold, that sentence is shown
 * as a banner, so the state of the project is the first thing a visitor
 * reads.
 */
function topPage({ text }) {
	const lead = text.match(/^## Status\s+\*\*(.+?)\*\*/ms)?.[1].replace(/\s+/g, ' ');
	return {
		// The README's heading is the project name; do not repeat it after
		// the site title in the browser tab.
		head: [{ tag: 'title', content: 'linux-pharo' }],
		...(lead ? { banner: { content: `Status: ${escapeHtml(lead)} <a href="#status">Details</a>` } } : {}),
	};
}

export const collections = {
	docs: defineCollection({
		loader: repoDocsLoader({ extra: { 'README.md': topPage } }),
		schema: docsSchema(),
	}),
};
