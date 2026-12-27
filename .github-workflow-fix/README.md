# Manual workflow installation

The Arena GitHub App used for this repository may not have the `workflows`
permission. Git therefore rejects pushes that create or update
`.github/workflows/*.yml`. (The SIP workflow is also committed directly at
`.github/workflows/sip-kernel.yml` whenever the push is accepted; the
`.fixed` copies below are the fallback for when it is not.)

The workflow source is kept here as `build-kernel.yml.fixed` so the rest of
the project can still be pushed. To enable it in the repository web UI:

1. Open <https://github.com/navidhaghpanah/a70q>.
2. Create `.github/workflows/build-kernel.yml` (create the folders if needed).
3. Paste the contents of `.github-workflow-fix/build-kernel.yml.fixed` into it
   and commit through the web UI.
4. Open **Actions → Build Kali NetHunter Kernel for Galaxy A70 → Run workflow**.

For the SIP kernel the same fallback applies: `sip-kernel.yml.fixed` is
identical to `.github/workflows/sip-kernel.yml`. Paste it at
`.github/workflows/sip-kernel.yml`, then run **Build SIP Kernel for Galaxy
A70** with `enable_sip=1`, `upload_to_release=true` and
`release_tag=sip-kernel-a70q-e4bea6f` to attach the built ZIP to the
existing asset-less prerelease. For a LineageOS 22.2 (Android 15) build
pick `kernel_profile=los22.2` and a separate tag such as
`sip-kernel-a70q-los22.2` so the two ZIPs do not overwrite each other.
That upload must happen in Actions because
`uploads.github.com` is blocked in the agent sandbox.

No token or password is needed for this manual step. The build script itself
can also be run locally without installing the workflow.
