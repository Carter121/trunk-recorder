# Trunk Recorder releases

On the build PC, set `SSH_TARGET` to an SSH alias or `user@host` in `.env.build-and-send`. Run `./build-and-send.sh` to build the image and stage a release. Each release contains the image, its ID, the project’s `docker-compose.yml`, the deploy script, and a checksum manifest.

Install `launcher.sh` once as `~/trunk-recorder-deploy/deploy` on the server and make it executable. If the launcher is installed elsewhere, set `SSH_DIRECTORY` on the build PC to the launcher’s directory (absolute or relative to the SSH home). Each upload includes the current deploy script, which the launcher verifies and runs from the selected release.

From an interactive shell on the server, use the release ID printed by the upload:

```bash
~/trunk-recorder-deploy/deploy YYYY-MM-DD-N --check
~/trunk-recorder-deploy/deploy YYYY-MM-DD-N
```

`--check` verifies the bundle and previews the change. Deployment prompts before loading the image and recreating the service. Check the logs and confirm that decoding has resumed.

To restore the prior Compose configuration and image after deploying that release, run:

```bash
~/trunk-recorder-deploy/deploy YYYY-MM-DD-N --rollback
```
