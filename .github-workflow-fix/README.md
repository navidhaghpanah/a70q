# Manual workflow installation

The Arena GitHub App used for this repository does not have the `workflows`
permission. Git therefore rejects pushes that create or update
`.github/workflows/build-kernel.yml`.

The workflow source is kept here as `build-kernel.yml.fixed` so the rest of
the project can still be pushed. To enable it in the repository web UI:

1. Open <https://github.com/navidhaghpanah/a70q>.
2. Create `.github/workflows/build-kernel.yml` (create the folders if needed).
3. Paste the contents of `.github-workflow-fix/build-kernel.yml.fixed` into it
   and commit through the web UI.
4. Open **Actions → Build Kali NetHunter Kernel for Galaxy A70 → Run workflow**.

No token or password is needed for this manual step. The build script itself
can also be run locally without installing the workflow.
