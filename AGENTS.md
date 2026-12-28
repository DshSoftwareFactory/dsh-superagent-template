# AGENTS.md: working on the templates

[dsh-personal-template](https://github.com/DshSoftwareFactory/dsh-personal-template) and [dsh-superagent-template](https://github.com/DshSoftwareFactory/dsh-superagent-template) are two versions of the same deployment.

## Keep both templates in sync

**What they share must be the same in both at all times.** Whenever you change it in one, make the same change in the other: open a pull request on each repository, link them to each other, and have them merged together.

- **Files that are in both** are identical, except for what only one template needs: its add-ons, its secrets, its names, and the Superagent's own settings and checks.
- **Within the files that differ** (`compose.yaml`, `compose.providers.yaml`, `stack.env`, the workflows, `README.md`), the common parts are still shared: the `tailscale` service, the hardening options, the workflow steps, the setup instructions.
- **Version updates** count too: the DSH Software Factory release, the other images and the GitHub Actions.
- **This file** is the same in both.

Before you open a pull request, compare the two, checked out side by side. Every difference must be one that only one template needs:

```sh
diff -r --exclude=.git dsh-personal-template dsh-superagent-template
```

If you find a difference that should not be there, fix it or report it.

This rule is for the two templates. It does not apply to a repository made from one of them, whose settings are its own.
