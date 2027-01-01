# Sync a vault with an iPhone

> **Experimental. Use a disposable vault.** Keep independent backups. After an interrupted upload, undoing the edit before the next sync can cause the remote copy to replace that undo. Renaming a note to a name the service cannot accept can remove the original from other devices.

New pairings encrypt Markdown and filenames before they leave the device.
The Mac and iPhone keep ordinary local Markdown and work offline. The server
needs one bearer token and one R2 bucket. It never receives the vault key.

```text
Mac Markdown -> Blood seals records -> Worker -> R2
                                         |
iPhone Markdown <- CryptoKit opens records
```

Both directions use the same format. Local files, Git history and device backups
are outside sync encryption. Use storage you trust for those copies.

## Try it on a private network

On the Mac, start the Worker with Wrangler 4 and Node. It listens on loopback.
In another terminal, expose it privately using Tailscale on a free port.
Check `tailscale serve status` before choosing the port.

```sh
bash sync/serve.sh
```

```sh
tailscale serve --bg --https=9561 http://127.0.0.1:8791
hematite --vault "$HOME/Notes copy" sync setup http://127.0.0.1:8791 notes --stdin \
  < "$HOME/Library/Application Support/Hematite Sync/token"
hematite sync
hematite sync status
hematite sync export "$HOME/hematite-recovery.json"
hematite sync pair https://MAC.TAILNET.ts.net:9561
```

Start with a copy. Replace the server address with the HTTPS address of the Mac.
Check `data.encrypted` in the status reply. On the iPhone, open the left sidebar,
tap the gear, then **Sync**, and tap **Paste**. Confirm **End-to-end encrypted** there.

![Encrypted pairing](shots/encryption/paired-after.png)

**Anyone with the pairing can read and write the vault.** Transfer it privately.
`sync pair` puts it on the clipboard, marked as concealed for clipboard managers
that honor the marker. Clear the clipboard on both devices afterward.
Universal Clipboard can carry the text between devices. The alternate route is to
put an exported setup called `hematite-setup.json` in the app's folder in Files.
The app removes the file at import. Avoid shared or automatically backed-up locations.
For this route, the endpoint in the export must be reachable over HTTPS from the phone.
Only the endpoint may need to change from the Mac's loopback address.

## Upgrade an existing vault

Profiles created before v2 stay on the original protocol. The iPhone labels them
**Unencrypted sync**. To select this mode for a new compatibility test, add
`--legacy` before `--stdin` at setup. A manual server and token entry on the
iPhone also uses the legacy protocol.

1. Update both apps and the Worker. Check that `/health` advertises `encrypted: 2`.
2. Finish syncing pending edits on all devices. Check the Mac folder has everything.
3. Back up the Mac folder and stop any `sync watch` process.
4. Run these commands in the paired profile.

```sh
hematite sync encrypt
hematite sync
hematite sync export "$HOME/hematite-recovery.json"
hematite sync status
hematite sync pair https://MAC.TAILNET.ts.net:9561
```

5. Disconnect the old iPhone pairing and paste the new one. The phone uses a
   separate local folder. Check a note in both directions before resuming the watcher.
6. Retire old clients. **The previous server copy remains readable.** Handle its
   removal, old backups and retention separately once the new copy is verified.

The upgrade generates a new namespace, leaving the old one independent.
Repeating `sync encrypt` keeps the existing key. It is not a rotation command.

## Recovery

Move the recovery file to secure storage outside the vault. It contains the server
address, local vault name, opaque namespace, server token and 256-bit vault key.
Create it once per pairing and update it after changing connection details.
A fresh `sync setup` creates a different vault, even with the same name and token.

On a second Mac use an unpaired profile with an empty folder and import the file.

```sh
mkdir -p "$HOME/Restored notes"
export HEMATITE_HOME="$HOME/Library/Application Support/Hematite recovery"
hematite --vault "$HOME/Restored notes" sync join --stdin < "$HOME/hematite-recovery.json"
hematite sync
```

Pair again from a Mac that still has the key if an iPhone is lost. The phone uses
[device-only Keychain storage](https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly).
If no device or backup retains the key, the server cannot recover the encrypted
copy. Start over from local Markdown. If a pairing is exposed, use a fresh vault
key and rotate the service token. Disconnecting a device only forgets its local
credentials. It does not revoke a copied key.

## Put it on Cloudflare

Only local execution and a dry run have been tested. These commands create
resources if run past the dry run. Cloudflare bills usage beyond its free allowance.
Keep a copy of the service token outside the repository. Never give the Worker a
recovery file or a vault key.

```sh
cd sync
wrangler deploy --dry-run
wrangler r2 bucket create hematite-notes
(umask 077; set -C; openssl rand -hex 32 > "$HOME/hematite-service-token")
wrangler secret put SYNC_TOKEN < "$HOME/hematite-service-token"
wrangler deploy
```

Use the Worker's HTTPS URL instead of loopback for `sync setup`. Pass the
service token over stdin. The server address authenticates the connection with
TLS, and the token grants access to the bucket. The separate vault key protects
note contents from the service.

## On the Mac

| Command | Result |
| --- | --- |
| `sync setup ENDPOINT NAME --stdin` | Create an encrypted pairing with a fresh device-generated key. |
| `sync` | One two-way run. Add `now --allow-deletes` after checking a held deletion. |
| `sync status` | Offline report including `data.encrypted`, pending changes and the last result. |
| `sync watch 10` | Repeat every 10 seconds until interrupted. |
| `sync pair [ADDRESS]` | Copy a setup for the iPhone. Supply a reachable address for a loopback service. |
| `sync export PATH.json` | Save a private recovery file with mode 0600. The destination must be new and outside the vault. |
| `sync join --stdin` | Import an encrypted pairing from the recovery file. |
| `sync encrypt` | Upgrade this profile from legacy to encrypted sync. |
| `sync off --forget-key` | Remove this profile's credentials and sync memory. Keep the notes. For legacy profiles `sync off` suffices. |

Each command returns JSON. Run states include `ok`, `pending`, `attention`,
`offline`, `setup`, `held` and `error`. The desktop picks up arriving notes
like any outside edit and protects open drafts.

| File in the profile | Contents |
| --- | --- |
| `sync.json` | Endpoint, local vault name, folder, device and public encryption scope. Keep the name and scope together. |
| `sync-secret` | Token and key in a private file with mode 0600. Only present for v2. |
| `sync-token` | Legacy token only. |
| `sync-state.json` | Local agreement, observed revisions and cached listing. Keep it to retain rollback detection. |
| `sync-status.json` | Last result and local paths. |
| `removed/` | Notes another device deleted. |

Keep the profile private and outside the vault. Sync uses `folder` from
`sync.json`, whichever vault the window shows.

## What happens to an edit

- Every replacement names the encrypted version it supersedes.
- Concurrent edits keep both texts. A local copy such as `Note (conflict iPhone 1a2b3c4d).md` syncs too.
- An edit wins over a simultaneous deletion.
- A deletion creates a sealed marker. The receiving device keeps a recoverable local copy.
- Deleting more than four notes and over half the vault requires confirmation.
- Emptying a previously synced folder also triggers a hold.
- A dropped reply or a restart is safe to retry.

Both devices use [the Blood planner](../engine/sync_plan.blood).

## Encrypted protocol

[Blood](../engine/sync_crypto.blood) and [CryptoKit](../ios/Sources/VaultCipher.swift)
use [HKDF-SHA256](https://developer.apple.com/documentation/cryptokit/hkdf) with a
random 32-byte root key. The salt is the UTF-8 string `hematite-sync-v2/{vault}`.
Four independent 32-byte outputs use the labels `scope`, `names`, `metadata`
and `bodies`. The scope is hex encoded. The object ID is the lowercase hex
[HMAC-SHA256](https://developer.apple.com/documentation/cryptokit/hmac) of the
UTF-8 relative path under the names key.

Each record has two [AES-256-GCM](https://developer.apple.com/documentation/cryptokit/aes/gcm)
boxes, each with a fresh random 12-byte nonce, ciphertext and 16-byte tag.

- Metadata seals three UTF-8 fields separated by LF. They hold the decimal generation,
  the local content version or `-` for deletion, and the relative path. The authenticated
  data is `{scope}/{id}`. The combined box is standard padded Base64.
- The body seals the note bytes or an empty buffer for a deletion. Its authenticated
  data is `{scope}/{id}/{base64-metadata}`. This binds the body to that header.
- The planner's local MD5 fingerprint only compares note versions. The server
  ETag identifies a ciphertext for conditional writes. Authentication comes from
  the GCM tags. No plaintext content fingerprint is sent separately.

The service sees object sizes, counts, timing, access patterns, request information
and which opaque object changed. It can deny service. Devices with intact local
state reject missing or older records and conflicting headers at the same generation.
A new device cannot prove a server supplied the latest complete vault. There is
no independent transparency log or external security audit.

## API

Supply `Authorization: Bearer TOKEN` except on `/health`. Both v2 IDs are 64
lowercase hex digits. The service stores encrypted objects under a separate
`.sealed/` prefix. A single [conditional R2 write](https://developers.cloudflare.com/r2/api/workers/workers-api-reference/)
updates the ciphertext and sealed metadata together.

| Request | Answer |
| --- | --- |
| `GET /health` | Service identity and supported protocol versions |
| `GET /v2/{scope}` | `{"api":2,"files":[{"id","version","meta"}]}` with an ETag. Send `If-None-Match` for a 304. |
| `GET /v2/{scope}/{id}` | Opaque binary body and its ETag |
| `PUT /v2/{scope}/{id}` | Ciphertext with `Hematite-Meta`. Send `If-Match: "version"` for replacement or `If-None-Match: *` for creation. Returns the new version. |

There is no v2 DELETE. A deletion is an authenticated PUT. The separate v1
interface uses `GET /v1/{vault}` and `GET`, `PUT` or `DELETE` on
`/v1/{vault}/{path}`. It accepts plaintext Markdown and retains deletion flags.
Neither encrypted client falls back to v1 when a key is missing.

| Status | Meaning |
| --- | --- |
| 400 | Invalid record or path |
| 401 | Wrong token |
| 412 | A newer version won the race |
| 413 | Over 8 MiB plus encryption overhead |
| 428 | Missing write precondition |
| 503 | Storage unavailable or rate limited. Try again. |

## Limits

- Markdown only. Images, attachments and Base files stay local.
- A rename travels as a deletion and a new note.
- One token opens every namespace in the bucket. Use a second service to separate people.
- Sync runs on the iPhone in the foreground and briefly after leaving the app.
- Names must be in composed Unicode (NFC). Case-only collisions are reported.
- Another editor saving at the exact instant an incoming file replaces it can still lose an edit.
- After a Mac restart, run `bash sync/serve.sh` again. The Tailscale route and data stay.
- No server history. Use [local history](git.md) and independent backups.
- Deletion markers stay in storage.
