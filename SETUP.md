# PowerMon setup

These packages install PowerMon and its backup engine as a background service. They include the illustrated user manual and an empty starter configuration. No real accounts, readings, floor layout, or credentials are distributed.

## Choose the package

| System | Package | Start setup |
|---|---|---|
| Windows x64 (Intel/AMD) | PowerMon-Setup-windows-amd64.zip | Extract all files, then double-click Setup.cmd |
| Windows ARM64 | PowerMon-Setup-windows-arm64.zip | Extract all files, then double-click Setup.cmd |
| Linux x64 with systemd | PowerMon-Setup-linux-amd64.tar.gz | Extract, then run sudo ./setup.sh |
| Linux ARM64 with systemd | PowerMon-Setup-linux-arm64.tar.gz | Extract, then run sudo ./setup.sh |

Use a currently supported Windows or Linux release. Windows needs Windows PowerShell 5.1+, administrator rights, and the native Windows service manager. Linux needs Bash, systemd, GNU coreutils, iproute2 (`ss`), and user/group administration commands. No Go compiler, Python runtime, or separate database is required on the destination. Setup itself does not need an internet connection.

## Windows

1. Download and extract the whole ZIP into a folder. Do not run setup from inside the ZIP viewer.
2. Double-click **Setup.cmd**. Accept the Windows administrator elevation prompt after verifying the package came from your trusted source.
3. Wait for the installation result. Program files go in `C:\Program Files\PowerMon`; configuration is `C:\ProgramData\PowerMon\powermon.yaml`; data and keys are in `C:\ProgramData\PowerMon\data`.
4. Open **PowerMon → Open PowerMon** in the Start menu, or browse to `http://127.0.0.1:8090` on that machine.
5. Create the first Administrator, then follow the included **PowerMon Manual**.

The service starts automatically, using the virtual account `NT SERVICE\PowerMon`, rather than LocalSystem. The service can modify its state, but cannot modify installed program files. Windows controls access through ACLs. The setup launcher uses a process-only PowerShell execution-policy override; it does not change the machine's execution policy. The scripts/executables are not publisher-signed; enterprise application-control policy may require IT approval or signing before deployment. Do not disable those policies globally.

Use Services (`services.msc`) to inspect, stop, or start **PowerMon**. Additional service environment configuration (TLS, a trusted proxy, or PostgreSQL) is an IT administration task; read the application README before enabling remote access. The default Start menu shortcut points to localhost:8090; update it if you intentionally change that address.

## Linux

From the extracted directory:

```sh
./setup.sh --check
sudo ./setup.sh
```

The installer creates a dedicated `powermon` system user and enables the hardened `powermon.service`. Program files are root-owned in `/opt/powermon`, configuration is `/etc/powermon/powermon.yaml`, and data/keys are under `/var/lib/powermon`. Optional environment settings go in the private `/etc/powermon/powermon.env` file. The desktop application menu includes a localhost dashboard shortcut where desktop integration is available.

```sh
sudo systemctl status powermon
sudo journalctl -u powermon -n 60
sudo systemctl restart powermon
```

Open `http://127.0.0.1:8090` on the server and create the first Administrator. On a headless server, an SSH local port forward can give your browser access without opening PowerMon to the network. Keep the origin at localhost or a loopback IP. Network shares/external backup disks need access permissions for the `powermon` user and a systemd `ReadWritePaths` override for the chosen backup folder; the default service only writes configuration and state directories. Mount protected backup storage before starting scheduled backups. See the app README for trusted proxy and TLS configuration.

`./setup.sh --stage /absolute/new-directory` creates a staging tree without changing users or services. This is a packaging/test option, not a working installation or a substitute for the normal root installer.

## Updating a managed installation

1. Create and verify a recovery point. Keep the recovery kit securely apart from the repository.
2. Extract the new package and run setup again. The installer stops the managed service before replacing program files, preserves configuration/history/keys, and starts the service again. Expect to sign in again after the restart.
3. Confirm the service, device readings, and backup readiness. Earlier executables are retained as `.previous` files for diagnosis; they are not a data backup or a complete automatic rollback.

Linux preserves an existing installed unit and environment file. Review future service-template security updates with your administrator. Windows preserves the service identity/command on upgrades; if you customized its service account, retain the appropriate state ACLs. Setup does not silently overwrite customized equipment settings.

If installation stops with an error, read it and inspect service status. Do not delete configuration or data to make an error disappear. After correcting the cause, rerun setup. A failed first Windows service registration may require administrator cleanup before retrying; see the service-removal instructions below.

## Moving the existing desktop installation

Setup refuses to take over an unmanaged installation or a busy default port. It does not silently import the working project's database.

1. Back up and verify the existing installation; export a portable ZIP for migration.
2. Stop the old collector before enabling collection from the new machine/service.
3. Install the destination service, then stop it while importing data.
4. Use the new PowerMon executable's `restore --archive FILE --destination NEW_FOLDER` command to recover into an unused staging folder.
5. Copy the restored YAML to the service configuration path, and copy the restored data directory contents (including notification keys) into the service data directory while the service is stopped. Keep the original data until validation is complete. Apply the service account's owner-only/modify permissions to the copied data.
6. Copy the repository and recovery kit separately if retaining incremental backup points. Restore `backup-repository.key`, point the backup schedule at the new folder, and review permissions. A portable ZIP is independent of the source repository key.
7. Review restored listen/gateway settings and start the service. Sign in with a restored account. Review and re-enable backups and notifications, which recovery initially pauses.

On another machine, TLS files, service environment secrets, and external PostgreSQL history require separate migration. Do not run two collectors against the same equipment unintentionally.

## Removing the service while keeping data

Linux:

```sh
sudo systemctl disable --now powermon
sudo rm /etc/systemd/system/powermon.service
sudo systemctl daemon-reload
```

Windows, from an elevated PowerShell:

```powershell
Stop-Service PowerMon
sc.exe delete PowerMon
```

These steps retain binaries, configuration, history, encryption keys, and backups. Keep data and recovery material until you have confirmed it is no longer needed. Removing the program directories and shortcuts can be done separately by an administrator.

## Verification and scope

`SHA256SUMS` detects damaged or mixed package contents; it does not establish publisher identity. Setup validates packaged files before installing. Obtain the archive and its checksum from a trusted source. Remote access/firewall rules are not enabled by setup. The application remains read-only toward meters.

Linux package verification and staged fresh-install/upgrade preservation are tested in the build workspace. Native Windows service installation and full Linux system-service startup must still be checked on destination operating systems; the live desktop installation is not replaced while producing these packages.
