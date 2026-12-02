# Marrow's Compendium of Dragonslaying

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/K2K82BNAQK)

Warrior guides for World of Warcraft (Fury and Arms). Read them at **https://marrowwow.com**.

- **Marrow's Eternal Compendium of Dragonslaying** (World of Warcraft: Forever, in progress): https://marrowwow.com/compendium/
- **Marrow's Compendium of Dragonslaying** (World of Warcraft Classic, kept as is): https://marrowwow.com/classic/

## Layout

- `eternal/` - the Eternal book (bookdown). Its numbers come from wowsims; see `eternal/SIMS.md`.
- `classic/` - the Classic guide (bookdown). Renders into `docs/classic/`.
- `docs/` - the website, served by GitHub Pages at marrowwow.com: `docs/compendium/` (the Eternal book), `docs/classic/`, the landing page
  (`docs/index.html`, hand-written) and `docs/eternal/`, which redirects the launch-day links to `/compendium/`.

## Publishing

From `eternal/`, run `Rscript deploy.R`. It renders the book and copies it into `docs/compendium/`. Commit and push
`docs/` to publish it. `Rscript deploy.R --posit` also updates the old Posit Connect Cloud copy.
