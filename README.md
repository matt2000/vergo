# vergo

Vergo is both a cli utility and a Nimble package for enforcing semantic
VERsioning via (G)it (O)ps.

If you don't know what Semantic Versioning is, see `http://semver.org/`.

A "Vergo string" is: `{semver}[-{release-extension}][+{dev-extension}-{githash}[.{diffhash}]]`

vergo attempts to adhere to a strict subset of Semantic Versioning 2.0.0.

The vergo cli never pushes; it operates on the local repo only. Remember to push
both commits and tags, if you so intend. (You probably do.)

## Dependencys
- Nim, if you want to use the library for your Nim projects, or compile your
own CLI.
- Git

## Usage

`> vergo`: print current vergo string for current working directory repo.

`> vergo up[date]`: Write current vergo string to repo root `version.txt`

`> vergo verify`: Exit 1 with a message on stderr if repo version.txt does not match current vergo string.

`> vergo tag`: Verify and if successful and checkout is clean, tag HEAD with semver.

`> vergo (commit|ci)`: Equivalent to `vergo up && git commit -m 'version update' version.txt`

`> vergo (install|hooks)`: Install the vergo git hooks in the current repo.

`> vergo release <semver>`: Validate `<semver>`, write it to version.txt, then verify and tag.

`> vergo (help|-h|--help)`: Print usage info.


## Hooks

Pre-push hook ensures version.txt is valid and consistent with existing (local!)
tags.

## License

GPLv3. Contact author for dual-licensing inquiries.

## This Repo layout

This is about the vergo source code itself; As a vergo user, you can organize
your repo however you want, except only that we expect version.txt to be in
your repo root.

- src/ : Source code, in Nim, because its a cool language that not enough people know about.
- autocomplete/ : autocomplete scripts for the common shells (bash, zsh, powershell?)
- dist/: Empty until you build it.
- .githooks/: I bet you can guess.
- install.sh : If you have ~/bin/ or ~/.bin/ on your $PATH, copies `dist/vergo`
  to there. Or else adds dist/ to your $PATH, if we can detect your shell and the correct rc/profile
  script to update. Also installs auto-complete, if we can. Reports if we can't.
- tests/: Somebody probably read these, right?
- Justfile : `just make` to build into dist. `just install` to make and run install.sh. `just -l` to learn more. `brew install just` if it doesn't work.
- .gitignore : The standard tmp files & such, plus anything under dist/.
