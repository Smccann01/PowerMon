# PowerMon

A standalone Go power-monitoring application for Modbus TCP gateways, including MOXA MGate MB3170. The browser UI is embedded in the binary. There is no FieldView dependency, simulator, seeded telemetry, or register discovery scan.

This is the first working implementation of `PowerMon Build.md`. Read `docs/IMPLEMENTATION.md` for the exact feature coverage and commissioning limits.

## Launch

```bash
cd /home/r2d2/Desktop/PowerMon
./start.sh
```

Open **http://127.0.0.1:8090**. The initial configuration is intentionally empty. A running instance already owns its data file; do not start a second instance against the same directory.

From source (Go 1.26.7 or later):

```bash
go build -o bin/powermon ./cmd/powermon
./bin/powermon setup       # create empty configuration if missing
./bin/powermon start
```

Stop with Ctrl+C or the operating system service manager. Data and alarms survive restarts in `data/powermon.db`. The local file is exclusively locked to prevent multiple collectors using the same store.

## Connect real equipment

1. Get the meter's exact manufacturer, model, firmware, and official register map. Verify whether the document uses zero-based PDU addresses or one-based register references. PowerMon accepts **zero-based PDU addresses**.
2. In **Setup → Add gateway**, enter the actual host, port, timeout, and conservative serial request limit.
3. Import a profile containing the documented registers. See `profiles/README.md` for its schema. Enabled meters require `verified: true` and a nonempty `source` reference. This is an operator attestation; the software cannot independently verify a vendor register map.
4. Add the meter's gateway, Modbus unit ID, and profile. Meters start disabled in the wizard. Confirm the profile against actual equipment before enabling polling.
5. Inspect raw register words, decoded values, units, and quality on the device page. Compare the first readings with the meter display or a trusted instrument.
6. Add electrical and communication alarm rules with appropriate thresholds. No undocumented alarm thresholds are enabled automatically.

A gateway TCP test establishes connectivity only. It does not prove the meter identity or correctness of a register map. Polling uses functions **03 and 04 only**. Other function codes are rejected before connecting. No write route exists in the API.

## Historian

Local bbolt storage is always enabled and commits readings before publishing them. It stores raw words, decoded values, quality, register/function, unit ID, timestamp, and latency. Failed polls have null values and explicit quality. No last-good value is promoted to a current reading.

Local retention defaults to raw 180 days (Administrators can extend this to 3,650 days under Backups → Live history), minute summaries 180 days, fifteen-minute summaries 730 days, and hourly summaries 1,825 days. Alarms and audit events have no automatic expiration. Summaries retain min/max/average/first/last/count/good count/bad count. Hourly cleanup removes expired records; bbolt does not automatically shrink the file, but reuses freed pages.

History chooses raw data through six hours, minutes through seven days, fifteen-minute summaries through ninety days, and hourly summaries for longer ranges. The chart labels aggregated data and leaves bad buckets and missing intervals disconnected. Raw CSV export and each API response are capped at 10,000 records; use smaller ranges for full exports. Summaries are aligned to UTC bucket boundaries.

Optional PostgreSQL replication:

```bash
export POWERMON_DATABASE_URL='postgres://USER:PASSWORD@HOST:5432/powermon?sslmode=verify-full'
./bin/powermon start
```

Supply the actual secret privately; do not commit it. The app creates `powermon_readings`, queues new real readings durably, and retries every five seconds. Inserts are idempotent. The queue is removed only after the database transaction commits. Historic readings collected before replication was enabled are not automatically enqueued. The UI can explicitly query PostgreSQL raw history; local history remains available during an outage.

`migrations/001_timescale.sql` optionally enables TimescaleDB and database rollups/retention. Review and execute it manually on a Timescale-enabled database. The standard Compose configuration uses ordinary PostgreSQL. The app's long-range chart currently reads local rollups; Timescale views can be queried directly with SQL.

## Access and secrets

The default listener is localhost. On first launch, create the initial **Administrator** through the setup form. There is no default password. Until that account exists, local requests retain bootstrap administration access; creating the first account ends anonymous access. Initial setup over a remote connection requires a configured administrator API token.

There are two named roles:

- **Administrator**: configuration, equipment, maps, alarm acknowledgment, accounts, backups, and notification records.
- **Viewer**: operational read access. Viewers cannot change configuration, acknowledge alarms, inspect backup files, or read account/audit administration data. They can change their own password.

Use **User accounts** to create accounts, change roles, reset passwords, or disable access. Usernames are immutable, lowercase, and 3–48 characters. Passwords/passphrases are 15–128 characters and stored using salted Argon2id (19 MiB, two iterations, one lane), following [OWASP password-storage guidance](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html). Passwords and hashes are omitted from user API responses and audit details.

Browser sessions use HttpOnly, SameSite=Strict cookies (Secure when served with TLS or through the configured HTTPS proxy). Session writes require a CSRF token. Sessions expire after eight hours or thirty minutes without requests, and are invalidated on restart. Changing an account's password, role, or disabled state invalidates its sessions. The last enabled Administrator cannot be demoted or disabled. Sign-in attempts are rate limited. Audit and alarm acknowledgment records identify usernames.

Optional API service access remains available:

- Service tokens must be randomly generated and at least 32 characters long (for example `openssl rand -hex 32`).
- `POWERMON_ADMIN_TOKEN`: administrator service access, audited as `service:admin`.
- `POWERMON_VIEWER_TOKEN`: viewer service access, audited as `service:viewer`.
- The former `POWERMON_OPERATOR_TOKEN` role is no longer supported. Remove it and create named Administrator or Viewer accounts.

For account recovery, a trusted server administrator can set `POWERMON_ADMIN_TOKEN` and restart PowerMon, then use **Configured API access** on the sign-in screen to reset the affected account's password. The token is stored only in that tab's session storage. Remove temporary recovery access when finished.

Non-loopback listeners require existing named accounts or an administrator token for initial setup, plus either `POWERMON_TLS_CERT` and `POWERMON_TLS_KEY`, or `POWERMON_TRUST_PROXY=true` behind an HTTPS reverse proxy. Set `POWERMON_TRUSTED_PROXIES` to the proxy peer IP CIDRs (for example `127.0.0.1/32,::1/128` for a local proxy). Untrusted peers and proxy requests without HTTPS are rejected. The proxy must replace incoming forwarded headers and set `X-Forwarded-Proto: https`. The flag does not create a proxy or TLS. Configuration should contain only designated equipment; PowerMon does not maintain a separate IP allowlist.

## CLI and deployment

```bash
./bin/powermon config validate
./bin/powermon config export
./bin/powermon status
./bin/powermon health
./bin/powermon devices
./bin/powermon gateways
./bin/powermon alarms
./bin/powermon profile validate path/to/profile.yaml
./bin/powermon test gateway GATEWAY_ID
./bin/powermon test device DEVICE_ID
```

Options follow the command and any IDs: `--config FILE --data DIRECTORY`. Device commissioning asks for `TEST` and requires the running collector to be stopped to avoid concurrent gateway reads. `setup` creates the configuration and directs you to the browser setup; the full terminal menu in the brief is not implemented.

`make test` runs the race-enabled tests and vet. `make release` builds CGO-free Linux/Windows binaries for AMD64 and ARM64 in `dist/`. Native Windows service integration and a PowerShell installer are included; service execution must be verified on Windows. `deploy/powermon.service` is a Linux systemd template. Create a dedicated service account and the paths listed in the template before installing it.

`docker compose up --build -d` requires `POWERMON_ADMIN_TOKEN` and `POWERMON_DB_PASSWORD` in the environment. The UI port is bound to host loopback and the database is not published. Container configuration and data use persistent named volumes. For remote access, put a TLS proxy in front. Container deployment has not been executed in this workspace.

## Backups

**Backups → Back up now → Export ZIP** exports a compressed ZIP containing configuration/profiles, the complete local database, optional notification credential key, and a manifest with SHA-256 checksums and record counts. It includes the floor map and its display settings, retained measurements and rollups, pending replication, alarms, alarm transitions, named accounts (including password hashes), backup settings, notification records, and audit records. The database snapshot is consistent; configuration changes are held while the bundle is created.

Verify and restore with the PowerMon executable for the destination machine:

```sh
./bin/powermon verify-backup --archive /path/powermon-backup.zip
./bin/powermon restore --archive /path/powermon-backup.zip --destination /path/new-installation
./bin/powermon config validate --config /path/new-installation/powermon.yaml
```

Restore validates checksums, configuration, database integrity, and record counts before creating the destination. The destination must not exist; existing installations are never overwritten. After reviewing the restored listen address and equipment configuration, start with:

```sh
./bin/powermon start --config /path/new-installation/powermon.yaml --data /path/new-installation/data
```

On Windows, use the matching Windows executable with the same commands and Windows paths. Environment settings (tokens, TLS files, service configuration, database URL) must be restored separately. The ZIP includes all **retained local** history; older history stored only in external PostgreSQL requires its own database backup/restore. A portable bundle supports a local database up to 16 TiB (subject to available disk space and processing time). Keep the original installation until the recovered one has been checked. Older standalone `.db` backups still require their matching YAML and an offline manual restore.

The automated restore test boots a new App from the recovered configuration and verifies floor geometry/capacity/readings settings, measurements, aggregates, alarm history, audit, and replication queue. Corrupt bundles, unexpected archive paths, and existing destinations are rejected.

## References

Protocol framing follows the [Modbus TCP implementation guide](https://modbus.org/docs/Modbus_Messaging_Implementation_Guide_V1_0b.pdf). Timescale retention/refresh decisions follow [retention with continuous aggregates](https://docs.timescale.com/use-timescale/latest/data-retention/data-retention-with-continuous-aggregates/). These references do not establish a meter-specific register map.

## Floor map

Open **Workspace → Floor map**. Administrators can choose **Edit layout**, add labeled RPU blocks, and drag them to match the data center. The inspector offers exact positions, width/height, rotation, and an optional link to a configured device. Drag a selected block's lower-right handle to resize; arrow keys move it. Grid snapping uses 20 layout units. Floor dimensions are layout units, not surveyed measurements.

**Save & lock** publishes the layout centrally. Locked blocks cannot be moved. **Cancel** reloads the saved layout. Editing drafts stay in the current tab when navigating between pages; reloading or closing the tab discards them after the browser's unsaved-change prompt. Conflicting edits from another browser are rejected, so cancel/reload the latest layout before reapplying your changes.

Drag empty space to pan, scroll or use +/− to zoom, and choose **Fit floor** to reset the view. An optional PNG/JPEG floor-plan background can be uploaded (2 MB maximum, up to 8000 × 8000 pixels), fitted inside the floor. There is one floor with up to 500 blocks in this version.

Unlinked RPUs show **UNASSIGNED**. Linked blocks show device quality and active alarm status from live collection; a missing/removed device is shown explicitly. Click a linked block in the locked view to open its readings and alarm list. Viewers can inspect the map; only Administrators can save edits.

In edit mode, select a linked RPU and choose **Edit device details** to change its name, site, room, gateway, Modbus unit ID, profile, polling interval, or collection status. **Save device** applies immediately through the audited configuration flow and restarts collection; it preserves the layout draft. Canceling the layout does not undo a device save. Concurrent changes to the same device are rejected; reopen the editor to load the latest details.

Blocks display a live power reading when the configured meter has an unambiguous total or single power metric. Ambiguous phase readings are not summed. Hover over or keyboard-focus an RPU for electrical readings with units, location, gateway/unit, profile, polling interval, active alarms, and last sample time. The selected RPU inspector also provides these details for touch users. Bad or stale samples display a dash instead of an old value. At small zoom levels, blocks simplify their text; full details remain available on hover.

The floor map, background, revision, and lock state are stored in the local database and included in its backup. Each saved revision records an audit event in the same transaction. The YAML configuration export does not contain the floor map.

## Live device trends

**Devices** displays monitoring cards with current readings and a rolling 15-minute chart. Select Power, Voltage, or Current per card. Click a device name for separate power, voltage, and current charts, raw-register details, and device alarms. The summary captions identify the particular metric being shown; values are not silently summed or averaged across devices/phases.

Phase A is blue, B amber, and C purple. Metrics with different engineering units are never overlaid on the same axis. Live charts update every three seconds without replacing the page or controls. **15m / 1h / 24h** select fixed ranges; **Live** follows new data. **Pause charts** freezes chart time while the current readings and alarm list remain live. Hover for timestamped readings; missing data is not interpolated. Dashed lines show configured high/low thresholds, and red markers identify alarm start times.

Longer ranges use the historian's labeled averages. Failed-quality aggregate buckets remain gaps. Raw results beyond the history limit are reported explicitly instead of silently showing an incomplete graph. Axes expand when needed and remain stable during a live session; changing range or metric resets them. Charts remain empty until real telemetry arrives.


## Capacity, maintenance, and alarm operations

In **Floor map → Edit layout**, select an RPU and use **Capacity & block readings**. Enter its rated **active-power capacity in kW** and a warning percentage (default 80%). Load uses the magnitude of the selected power reading, converting W/kW/MW to kW. Do not enter a kVA rating into the kW field. An unavailable or ambiguous reading produces no load estimate. Amber indicates the warning level; red indicates 100% or more. These are visual map indicators; configure a power alarm rule separately if an alarm episode is needed.

Choose the power metric explicitly when a profile contains several power measurements, and select up to three additional readings. Choices and capacity are saved with **Save & lock**, independently of device edits. Enlarge blocks or zoom in to expose more readings. Phase tables in hover/selected details and the device page compare A/B/C readings; spread is highest minus lowest and is unavailable unless all three readings are good.

**Devices → Edit device** updates the same equipment configuration as the map editor. **Maintenance** pauses polling and alarm evaluation, labels the device explicitly, and closes affected episodes with a maintenance reason. The note and state persist across restart. Ending maintenance resumes configured collection and fresh alarm evaluation; disabled devices/gateways remain disabled. Cosmetic name/site/room changes preserve active alarm episodes.

**Check connection** offers gateway TCP reachability and a read-only check of one documented register batch. A verified profile with a source is required for the register check. Checks are serialized with scheduled gateway polling and share its rate limit. Results and failures are audited; diagnostic values are never inserted as live telemetry. A successful check verifies that batch, not all registers or electrical scaling.

**Alarm console → Configure rules** supports adding, editing, and removing device rules, including high/low limits, derived measurements, three-phase imbalance, and communication conditions. Electrical rules expose violation delay, recovery delay, and hysteresis. Offline/stale thresholds are persistence seconds and replace the separate violation delay. Concurrent edits are rejected. **Transition history** records pending, active, acknowledged, recovering, and cleared states with timestamps, username (or historical actor role), evidence, and clear reason. Older episodes remain visible in the alarm console; detailed transition recording begins with this update.


## Automatic backups and recovery

PowerMon uses **restic 0.19.1** for encrypted, compressed recovery points that deduplicate unchanged chunks. The default is one backup every 24 hours and the last **7 recovery points**, stored in `<database-directory>/backups/repository`. Administrator settings allow 1–168 hours and 1–365 recovery points. Live history remains 180 days by default, independently extendable to 3,650 days. Recovery points each restore the full retained dataset; they are not seven separate full copies and do not need to be replayed in order.

Upgrading keeps existing ZIPs readable under **Previous ZIP backups**. The previous default of 14 copies becomes 7 recovery points; other customized counts and schedules are preserved. Legacy ZIPs are not automatically deleted or imported and continue to consume disk space. Changing the backup folder creates/uses a repository there; it does not move or delete the old folder.

**Back up now** queues a background job; leaving the page does not cancel it. The page shows the operation stage, actual repository file bytes measured at the last operation, full dataset size, newly added compressed bytes, the next scheduled run, and errors. Backup generation failures retry after five minutes. A recorded in-progress backup is marked interrupted after a restart. Unreadable or partial snapshots are not marked successful. The first complete point includes all retained local data. The incremental process still reads a full, consistent database snapshot each time; deduplication reduces repository storage, not snapshot I/O. Actual savings depend on database churn and compressibility.

The snapshot is staged in the backup folder, with checksums, database consistency and record counts validated. A repository index check must pass before retention removes expired snapshots. Only PowerMon-tagged snapshots in the selected dedicated repository are expired. Restic prunes chunks no retained snapshot needs; a further index check follows cleanup. Compression and deduplication are supplied by the established engine rather than a custom backup file format. See [restic backup output](https://restic.readthedocs.io/en/stable/075_scripting.html) and [snapshot retention](https://restic.readthedocs.io/en/stable/060_forget.html).

**Verify recovery** reads every stored data pack and restores the latest snapshot into a temporary folder to validate its manifest, configuration, database and counts. It also runs automatically once a week while automatic backups are enabled (first verification follows the first backup). Failed verification retries no more often than hourly. **Inspect** restores a temporary copy for an archived floor map, accounts, alarm and reading preview. Password hashes are never shown. **Restore** recovers into a new absolute folder on the server; existing folders and the running installation are never overwritten. Automatic backups are paused in the recovered installation until an Administrator reviews the destination and key. Named account passwords, history retention preferences and floor layouts survive restore; sessions do not.

**Download recovery kit** exports a ZIP containing `backup-repository.key` and recovery instructions. Store it securely on a separate device: the key decrypts all snapshots, and losing both it and the local key makes the repository unrecoverable. The automatic key lives in `<database-directory>/backup-repository.key`, outside the encrypted snapshots. No passwords are put in command arguments or status responses. The recovery kit is not a data backup; disaster recovery needs the entire repository folder as well.

To recover on another machine, copy the repository folder, recovery kit, and matching PowerMon/restic executables. Extract the kit, then use absolute paths:

```sh
./powermon snapshots --repository /backup/repository --password-file /safe/backup-repository.key
./powermon restore-snapshot --repository /backup/repository --password-file /safe/backup-repository.key --snapshot FULL_SNAPSHOT_ID --destination /srv/new-powermon
./powermon start --config /srv/new-powermon/powermon.yaml --data /srv/new-powermon/data
```

Review the recovered network and equipment configuration before starting. To continue the same repository, copy the recovery key to the new data directory as `backup-repository.key`, select the folder **containing** `repository` under Backups, and enable the schedule. Recovery history stored inside a snapshot may predate newer repository points; `powermon snapshots` lists points from the repository itself.

**Export ZIP** creates a standalone compressed portable copy on demand. It needs no repository key and includes account password hashes, so protect it. ZIP exports can be read here or with `verify-backup` / `restore`. Browser uploads remain limited to 512 MB compressed and 1 GiB extracted; use the CLI for larger files. Named-account browser downloads stream directly to the browser's download manager. Service-token downloads use the legacy buffered fetch workflow; use the CLI for very large exports in that mode.

Allow temporary space for one full database snapshot during backups or verification, and an additional compressed ZIP during export. Restore needs space for the recovered database. bbolt reuses freed pages but does not shrink its live file automatically. Repository usage excludes legacy ZIPs, live data, temporary working files, filesystem overhead and unrelated files. Use a separate drive or mounted backup storage for protection from disk failure; the default local folder alone cannot provide that protection. External PostgreSQL history, TLS/service settings and environment secrets require separate backups.

### Packaging the backup engine

`make package` produces `dist/linux-amd64`, `dist/linux-arm64`, `dist/windows-amd64`, and `dist/windows-arm64` folders with PowerMon, restic, a clean starter configuration and the MIT license. Keep both executables together. `scripts/package-backups.py` builds every restic target from checksum-verified v0.19.1 source with the reviewed dependency locks. Go and Python 3.12+ are required to package all targets. `make release` still produces the standalone PowerMon executables; supply restic separately when using them. Docker builds include restic from the same pinned source.

For source development, put restic beside the executable or on PATH; tests explicitly select `tools/restic`. `POWERMON_RESTIC` overrides discovery with an absolute executable path. Tests exercise the real engine and require it to be installed. Repository operations use local absolute paths and execute restic directly, without a shell. Cloud delivery is not configured by this integration; a mounted backup location is supported.

## Email, team channels, and SMS notifications

Administrators configure **Notifications** with three independent channels. All start disabled, and saving credentials alone does not send a test. Enable a channel and save to route **new** alarm activations and recovery events. Acknowledgment notices are optional. SMS defaults to critical alarms only. **Send test email**, **Send test to channel**, and **Send test SMS** explicitly send a test to the saved, enabled channel; provider charges may apply. No real provider credentials are bundled.

- **Email:** SMTP hostname, port, STARTTLS (usually 587) or implicit TLS (usually 465), username/password or app password, sender, and up to 20 recipients. TLS certificates are verified; insecure SMTP is not supported. PLAIN and LOGIN authentication are supported over TLS. An internal authenticated-by-network relay can omit username/password but must still use TLS. Normal account passwords do not work with every provider: OAuth-only accounts, including Microsoft 365 tenants with that policy, need a compatible SMTP relay. OAuth sign-in is not implemented. See [Microsoft SMTP AUTH guidance](https://learn.microsoft.com/en-us/exchange/clients-and-mobile-in-exchange-online/authenticated-client-smtp-submission).
- **Teams or Slack:** select the platform and paste its HTTPS incoming webhook URL. Teams uses an Adaptive Card message sent to a Workflows webhook that accepts the URL as its secret; tenant-only OAuth webhook authentication is not implemented. Slack uses its standard text webhook payload. A successful channel post does not guarantee a phone push or mention. See [Teams Workflows](https://learn.microsoft.com/en-us/microsoftteams/platform/webhooks-and-connectors/how-to/add-incoming-webhook) and [Slack webhooks](https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks).
- **SMS:** Twilio Account SID, API Key SID, API Key Secret, an SMS-capable Twilio sender, and up to 20 recipient numbers in `+countrycode` format. Twilio's account permissions, sender registration, trial restrictions and fees apply. Uses the default US API endpoint; other Twilio regions are not configured here. See [Twilio authentication](https://www.twilio.com/docs/messaging/api) and [message submission](https://www.twilio.com/docs/messaging/api/message-resource).

Each recipient/channel has a durable result and attempt count. **ACCEPTED** means the SMTP server or API accepted submission, not that a person received/read it. HTTP 429/5xx responses and SMTP pre-submission connection failures retry up to five total attempts, with waits of 1, 2, 4 and 8 minutes. Successful recipients are not resent when another recipient fails. Authentication and recipient rejections fail visibly. Ambiguous network/submission failures and a process interruption during sending become **UNKNOWN**, requiring provider-side verification rather than automatic resending. No delivery-receipt callbacks, escalation schedule, or inbound acknowledgment integration are implemented.

Events are queued durably with alarm transitions. Old NOT_CONFIGURED records remain history and are not replayed. Configuration changes cancel pending attempts from the old revision; events predating the saved configuration are skipped. Recipient lists are deduplicated. New events processed while every channel is disabled retain the no-transmission behavior. The internal stub remains available for compatibility but the UI now offers real channel configuration.

Credentials are sealed with AES-256-GCM in the database using the local `data/notification-secrets.key` (owner-readable/writable). API responses and audit entries omit passwords, webhook URLs and API secrets. Blank secret fields preserve stored values; explicit clear checkboxes remove them. Configuration writes require Administrator permission and the normal session CSRF checks. Saving is serialized against backup capture and delivery steps.

Backups automatically include the optional notification key alongside the encrypted settings. Restic protects the complete snapshot; standalone ZIP exports include the decryption key and must be treated as credential-bearing files. Old three-file ZIPs remain readable. Restoring recovers credentials but **pauses notification delivery** until an Administrator saves the desired enabled channels. Existing SMTP/Twilio/Teams/Slack accounts are external and are not provisioned by PowerMon.

Live history retention is saved in the database and included in backups. Hourly cleanup uses the configured rolling window. Reducing an extended window removes older readings at the next cleanup; extending it cannot recover readings already deleted. Summary retention is independent.

## Security hardening

Before the first account exists, local access permits account setup only; operational APIs require a named session or configured service token. The setup page is restricted to loopback peers and hostnames. Complete initial setup on the server before making it available to other people. Keep the listener on `127.0.0.1:8090` unless remote access is required.

PowerMon rejects ambiguous request paths and cross-origin requests, uses a restrictive Content Security Policy, and bounds concurrent authentication work and live event streams. HTTPS uses TLS 1.2 or newer; HTTPS responses set HSTS. Proxy deployments require the explicit trusted peer configuration above. Only expose the proxy port through your firewall, and use a private management network or VPN for remote access.

The packaged Linux service drops capabilities, isolates devices and temporary files, protects kernel settings, and creates private files with umask 0077. Install it under a dedicated `powermon` user with root-owned application binaries; only its configuration and data locations should be writable by that user. These service restrictions apply when running `deploy/powermon.service`, not when launching the desktop binary directly. Keep configuration directories, databases, encryption keys, recovery kits, and backup directories private. Encrypted notification secrets protect stored files; anyone controlling the app's operating-system account can also access its decryption keys.

Keep the OS and browser updated. Recheck Go dependencies with `go run golang.org/x/vuln/cmd/govulncheck@latest ./...` and scan the installed backup engine with `-mode=binary bin/restic`. This hardening is defense in depth, not a penetration-test certification or a guarantee against compromise.

The bundled restic 0.19.1 is built from checksum-verified upstream source with Go 1.26.7 and security-updated dependencies locked in `tools/restic-build/`. Its optional self-update feature is excluded; updates come through PowerMon packaging. This preserves the existing repository format. Backup executable lookup uses the executable beside PowerMon, an explicit absolute `POWERMON_RESTIC` path, or the system PATH; it does not search the working directory.
