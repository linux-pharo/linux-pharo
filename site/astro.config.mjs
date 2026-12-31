import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import { base, formerBase, repository, site } from './project.mjs';
import { formerUrls } from './src/former-urls.mjs';
import { sidebar } from './src/repo-docs.mjs';

export default defineConfig({
	site,
	base: base || '/',
	trailingSlash: 'always',
	integrations: [
		starlight({
			title: 'linux-pharo',
			description:
				'A port of the Linux kernel to the Pharo virtual machine: the design, the decisions and their reasons, a dated log, and the measurements.',
			logo: { src: './public/favicon.svg', alt: '' },
			favicon: '/favicon.svg',
			social: [{ icon: 'github', label: 'GitHub', href: repository }],
			customCss: ['./src/styles/custom.css'],
			sidebar: sidebar({ first: ['design', 'decisions', 'log', 'measurements'] }),
		}),
		formerUrls({ site, base, formerBase }),
	],
});
