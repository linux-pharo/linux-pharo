# The documentation site

<https://linux-pharo.github.io/> is built from the Markdown in
this repository with [Starlight](https://starlight.astro.build/): the top
page is the repository's `README.md`, the other pages are `docs/**/*.md`.
The files are read where they are. Nothing in them is written for the site.

## Writing pages

Add a Markdown file under `docs/` and it becomes a page.

- The first `# Heading` is the page title. No front matter is needed.
- Link to other pages by their relative path, for example
  `[the plan](design/plan.md#what-to-measure)`. The same link works on
  GitHub and on the site. A relative link to a file that is not a page
  (`LICENSE`, a script) goes to that file on GitHub.
- A directory under `docs/` is a group in the sidebar, named by the title of
  its `README.md`. Its pages are listed in the order in which that
  `README.md` links to them at the start of a table row or of a list item;
  the remaining pages follow alphabetically.
- Images are referenced by their relative path too and are stored next to
  the Markdown.
- If the "Status" section of the top-level `README.md` opens with a sentence
  in bold, the top page shows that sentence as a banner.

## Building it locally

Node.js 22.23.4 or later is needed.

```sh
cd site
npm ci
npm run dev          # serves http://localhost:4321/ and reloads on edits;
                     # restart it to see a new page in the sidebar
npm test             # builds into dist/ and checks the internal links
npm run preview      # serves the built dist/
```

`npm run check-links` fails if a link inside the site points to a page or
to a heading that does not exist. Links to other sites are not checked.

## How it is put together

| File | What it does |
|---|---|
| `project.mjs` | The site's address, its former path and the repository it is built from |
| `astro.config.mjs` | Starlight settings: title, mark, colour, sidebar order |
| `src/repo-docs.mjs` | Reads the Markdown, takes titles, rewrites links, builds the sidebar |
| `src/content.config.mjs` | Hands that loader to Starlight |
| `src/former-urls.mjs` | Writes the forwarding pages under `/linux-pharo/`, where the site was first served |
| `scripts/check-links.mjs` | The link check |
| `public/favicon.svg` | The mark: a lighthouse with a penguin at its foot, drawn for this project |
| `../.github/workflows/site-check.yml` | Builds and checks on pull requests and on `main`; publishes nothing |

## How it is published

The site is served from the root of `linux-pharo.github.io`, which GitHub
does only for a repository of that name. That repository,
[linux-pharo/linux-pharo.github.io](https://github.com/linux-pharo/linux-pharo.github.io),
holds a workflow and no pages: it checks out this repository, runs
`npm ci`, `npm run build` and `npm run check-links` in `site/`, and deploys
`site/dist` to GitHub Pages. It runs when it is started and, as a fallback,
every six hours. After a push to `main` here, start it with

```sh
gh workflow run pages.yml -R linux-pharo/linux-pharo.github.io
```

Search is [Pagefind](https://pagefind.app/), which Starlight runs at the end
of the build. It works in `npm run preview`, not in `npm run dev`.
