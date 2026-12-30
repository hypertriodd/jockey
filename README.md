# Jockey for macOS 13+
## Build Jockey 1.41

1. Extract the entire archive to a writable folder. Quit any previous copy of Jockey or Cove.
2. Open Terminal, type `cd ` with a trailing space, drag the extracted Jockey folder into the window and press Return.
3. Run `bash Build.command`. If Apple’s developer tools are missing, follow the installation dialog and run the command again once installation finishes. The included `Install-Compiler.command` can also run this check separately.
4. The build runs tests, compiles the Swift app and C serial helper, signs them locally, verifies the bundle and opens Jockey.app. Quit the app before moving it to Applications.

Requires a Mac with a current Swift toolchain supporting Swift 5.9 or later, Clang and the macOS SDK. Internet access is needed to fetch SwiftTerm 1.2.5 and its dependencies. Apple provides the compilers through Xcode or Command Line Tools. They are downloaded from Apple separately. See https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/

### Install into Applications
- `bash Install.command` builds if sources changed and installs to /Applications, so Jockey appears in Launchpad, Spotlight and Finder. It waits for you to quit a running copy first. Run it again after updating the source to upgrade. `--rebuild` forces a build, `--uninstall` removes the app but keeps preferences and Keychain items.
- `bash Package.command` creates `dist/Jockey-<version>.pkg` (double-click installer into /Applications) and `dist/Jockey-<version>.dmg` (drag Jockey onto Applications). Both are locally signed: on other Macs right-click → Open the first time.

### Homebrew from GitHub releases
`bash Release.command` publishes the version in Info.plist as a GitHub release (.dmg and .pkg) and updates `Casks/jockey.rb`, so this repository doubles as a Homebrew tap. Raise CFBundleShortVersionString and CFBundleVersion before each release. Publishing uses your `gh` login, which needs push access. Installing needs no token.

```
brew tap hypertriodd/jockey https://github.com/hypertriodd/jockey
brew trust hypertriodd/jockey
brew install --cask hypertriodd/jockey/jockey
```

Update later with `brew update && brew upgrade --cask jockey`. `brew uninstall --cask jockey` removes the app (`--zap` also deletes its preferences; Keychain items stay).

### Stable signing on this Mac
Without an Apple Developer ID, macOS identifies an ad-hoc signed app by its build hash, so every new version asks again for Keychain access to saved passwords (often twice: Always Allow, then the login password). To avoid that, Build.command signs with a self-signed code-signing certificate named **Jockey Local Signing** when it is in your login keychain, and falls back to ad-hoc signing otherwise. Keychain then trusts any build signed with that certificate, so after one last Always Allow, upgrades no longer prompt. It does not replace notarization: other Macs still need right-click → Open for the .dmg or .pkg.

Create it once (keep the private key only in your keychain):
```
cd "$(mktemp -d)"
printf '[req]\ndistinguished_name=dn\nprompt=no\nx509_extensions=ext\n[dn]\nCN=Jockey Local Signing\n[ext]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > c.cnf
openssl req -x509 -newkey rsa:3072 -nodes -keyout k.pem -out c.pem -days 3650 -config c.cnf
P=$(openssl rand -hex 16); openssl pkcs12 -export -legacy -inkey k.pem -in c.pem -name "Jockey Local Signing" -out id.p12 -passout pass:$P
security import id.p12 -k ~/Library/Keychains/login.keychain-db -P "$P"
rm -f k.pem id.p12
```
`security find-identity -p codesigning` lists it as CSSMERR_TP_NOT_TRUSTED, which is expected for a self-signed certificate and does not stop signing.

Trade-off: anything running under your account that can sign as Jockey can read Jockey's saved passwords without a Keychain prompt, and Keychain Access settings on the key did not make codesign ask in practice. That requires malware already running as you, which could also log keystrokes or read files, so the risk is accepted here. For a hard boundary, keep the identity in a separate keychain that stays locked except while building, or delete it (`security delete-identity -c "Jockey Local Signing"`) and accept a Keychain prompt per saved host after each upgrade. Releases must be built on a Mac that has this certificate, or installed copies lose the stable identity.

### Upgrading from Cove
Keep old folders as backups. Use a new private folder for future sync. The app retains the local.cove.ssh bundle identifier, preference keys, Keychain service and Cove- JSON file prefix for compatibility. Earlier Keychain items may still display the old name. Reauthorize Keychain access if macOS prompts. Avoid running both versions at the same time.

### Source layout
- Sources/Jockey contains the SwiftUI interface, SSH and SFTP launcher, Keychain, sync and console features.
- Helpers/serial.c implements the serial console.
- Helpers/MakeIcon.swift draws the app icon. Build.command regenerates Resources/AppIcon.icns when this file changes.
- Tests/JockeyTests contains the Swift tests. Run `swift test` from this folder on macOS.
- Package.swift defines the Swift package and dependency. Info.plist supplies the app metadata.

## First session
- Command-T opens a local zsh shell. Try `pwd` and resize the window.
- Command-N opens the host editor. Use a DNS name, SSH alias or IP. Set the actual port even for aliases. Leave the key blank for default OpenSSH authentication, or choose a private key file.
- Click the host for SSH. Verify the server fingerprint with its administrator before accepting a new host. Enter credentials only at the terminal prompt.
- Use the host menu for interactive SFTP. Try `lpwd`, `pwd`, `ls` and `bye`. Use `lcd` to choose a local folder before transfers.
- Switch tabs to revisit sessions. Close a finished tab with Shift-Command-W. Closing a tab or window terminates its sessions without confirmation. Save remote work first.

## Storage and limitations
Profile metadata including usernames and key paths is stored unencrypted in local macOS preferences. Optional passwords use the local macOS Keychain. Key files are never copied. System SSH configuration, agent and known_hosts apply. Deleting a profile leaves keys and known_hosts intact. No graphical file browser, automatic reconnect or session restoration. The app is locally signed and has no notarized installer.

For a smoke test, save a disposable profile, favorite it, restart Jockey, search by group and delete it. Test SSH and SFTP only against a server you administer or have permission to use.

## Optional online host sync
1. On the first Mac, open the **Local only** menu above Local terminal and select **Enable folder sync…**. Pick iCloud Drive, OneDrive, Dropbox or Google Drive (Jockey lists the ones it finds) and keep the folder name `Jockey`; Jockey creates that folder. **Other folder…** opens the system folder picker. Keep the folder downloaded locally.
2. Wait for the provider to upload the sync JSON file. On another Mac running this version, select the same synced folder. The Mac needs read and write access. A normal local folder alone cannot sync online.
3. Add a test host on one Mac. Use **Check now** on the second after the file arrives. Verify the address and port, edit its favorite status and check the first Mac. Remove the test entry and verify both copies disappear.

Jockey checks on launch, on edits, and every 20 seconds while open. “Folder is synced” means Jockey read and wrote the folder on this Mac (the sync menu shows when it last checked); it does not confirm the cloud upload. Check your provider for upload status. If sync fails, check permissions, available disk space and whether the JSON files are downloaded. Changes are saved locally for retry.

Jockey merges all hosts, including ones saved before setup. Each Mac writes a separate snapshot. Changes to different hosts combine. Simultaneous edits of one host resolve by higher revision number, then device ID, so one edit can be lost. Separately created entries with identical addresses remain separate. Deletions propagate. Offline devices may retain old copies until they reconnect. Stop sync on each Mac before removing the folder. Stopping keeps existing local and cloud copies. Choosing another folder later exports all current profiles there.

Hostnames, usernames, labels, ports, groups, favorites and revision IDs are readable JSON without additional app encryption. Never put secrets in these fields. Use a private trusted folder since anyone with write access can change server destinations. Check the destination before connecting. Passwords, private keys, key paths, SSH configuration and known_hosts are excluded. Choose key files separately on each Mac. Changing a destination remotely clears its local key selection. Verify host fingerprints independently on each Mac.

## Host list upgrade

The app imports both previous local lists once, keeps both entries if an ID collides and reuses old Keychain references. Existing cloud files are untouched. Sync starts off after upgrading. Review the combined list before linking a new private folder. Only locally cached entries are imported. Verify destinations before connecting.

## File browser

Open it from the sidebar (**Browse files…**) or a host's menu (**Browse files**). The tab shows this Mac on the left and the server on the right.

- **One login per tab.** Jockey runs `ssh -M -N` with a private control socket in your temporary folder. While it signs in, the right pane shows that terminal, so host-key questions, password prompts, the saved password with Touch ID, and SSH errors all work as in SSH tabs. Every listing and transfer then goes through `sftp` over that socket without asking again. Closing the tab ends the login and removes the socket.
- **Moving files:** select items and choose **Upload →** or **← Download**, right-click, or drag them onto the other side. Files and folders dragged from Finder onto the server side are uploaded. Drops go into the folder that side shows. Dragged rows use a Jockey-only type, so dropping one on Finder or another app does nothing, and a row can't be dropped into another host's tab. Dragging from the server side out to Finder isn't supported. Folders are copied recursively and merge into a folder of the same name. Jockey asks before replacing anything that already exists. During an upload or download the status bar shows the percentage, size, speed and estimated time left, based on the last 10 seconds. An upload counts what `sftp` has read on this Mac, which can run slightly ahead of the server. For a downloaded folder, the percentage and time appear once Jockey has added up its size on the server. **Cancel** in the status bar stops a transfer and can leave a partial file.
- **Navigating:** double-click a folder, use the up and home buttons, or type a path (`~` is the login folder on the server). The eye button shows hidden files. Jockey remembers the last folder on this Mac.
- **Changing files:** new folder, rename, and delete. Delete on this Mac moves items to the Trash. Delete on the server is permanent, asks first, and removes folders only when they're empty.
- Names may contain spaces, quotes, `*`, `?`, `[`, `#` or backslashes. Each is escaped so it means only itself.
- The tab counts as idle like other remote tabs, but a running transfer keeps it open.

## SSH tunnels

Add port forwards on a host's **Edit ▸ Tunnels** page, then choose **Start tunnels** in the host's menu. One login (shown in the tab's connection log, with the saved password and Touch ID as usual) carries all of that host's tunnels:

- **Local:** a port on this Mac reaches a host and port as seen from the server. Local 8080 → localhost 80 opens the server's web page at `localhost:8080`. **Open in browser** opens it.
- **Remote:** a port on the server reaches a host and port as seen from this Mac, such as Remote 9000 → localhost 3000 for a development server.
- **SOCKS proxy:** a SOCKS5 proxy on this Mac (for example port 1080) whose traffic leaves from the server. Set it in an app's proxy settings, or use `curl --socks5-hostname localhost:1080`.

Ports on this Mac listen on 127.0.0.1 only, so other machines on the network can't use them, and must be 1024 or higher. If a port is already in use, the tab closes the login and the log shows why, instead of leaving some tunnels missing. Tunnel tabs aren't closed for inactivity, because tunnels carry traffic without terminal output; close the tab to stop them. Tunnels are saved with the host, and folder sync shares them.

## File transfers (one file)

1. Choose a saved host's menu → **Transfer one file (SFTP / SCP)…**. Select the host and verify the login, address and port. SSH key settings are reused.
2. Leave SFTP selected unless an older trusted server requires legacy SCP. The panel uses the Mac's OpenSSH scp tool with -s for SFTP or -O for legacy SCP.
3. Upload one local file with Choose file and an absolute remote destination such as /tmp/ or /tmp/report.csv. For Download enter the full remote filename and select Save as. Wildcards and traversal segments are blocked. Legacy SCP paths accept only letters, digits, slash, dot, plus, underscore and hyphen.
4. Select Review. Confirm the destination and any replacement before starting. Authenticate in the new tab. Closing a running tab can leave a partial file. Duplicating a transfer reopens the form without repeating the copy.
5. To browse the remote host, use the file browser above, or Open interactive SFTP shell.

Verify with a disposable file by uploading, downloading it under a second name, and comparing the files. Test transfers only on authorized servers.

## Credentials

Enter a username and password in the host editor to save a password to the local Keychain. A blank password keeps any entry for this exact host ID, address, username and port.

**Automatic login.** When a saved password exists, SSH, SFTP and SCP sessions type it and press Return at OpenSSH's prompt for exactly this login and address (`user@host's password:` or `(user@host) Password:`), within two minutes of connecting. It is sent once per session: if the server rejects it, SSH asks again and you type the password yourself, so a wrong saved password cannot lock the account. Prompts from sudo, su, key passphrases or SSH to another host are never answered. Hosts reached through an SSH config alias may show a different name in the prompt; use Fill password there.

**Touch ID.** Before Jockey uses a saved password, for automatic login or Fill password, it asks for Touch ID, or your Mac password when Touch ID is unavailable. It only asks when the host has a saved password. It asks every time a saved password is used; tabs connecting at the same moment share one prompt. Touch ID comes before any Keychain dialog, and the password is read only after you approve. Cancel and nothing is filled. Turn it off in Jockey ▸ Settings… (⌘,). This check is enforced by Jockey; the Keychain item itself is unchanged, and Apple's hardware-bound Keychain access control would need a Developer ID.

**Fill password.** Only use Fill password when you have verified the SSH destination and see its password prompt. Confirm, then press Return. This sends text directly to the terminal, which can expose it if used at a shell or untrusted prompt. Passwords with control characters are unsupported. Key passphrases still use SSH prompts or the SSH agent.

**Named passwords.** Open the arrow next to Fill Password and choose **Manage passwords…** to save any number of passwords, each with a name you can change at any time (for example `sudo · web servers`). They appear in the Fill Password menu of every terminal tab, including local shells, and use the same Touch ID check, or the same confirmation when Touch ID is off. Jockey types the password without Return and never fills a named password by itself. Passwords are stored in this Mac's Keychain; only their names are in preferences. Neither is synced.

Forget saved password removes the current destination's local entry immediately. Use it before deleting a host or changing its details. Old entries including those for remotely deleted hosts may remain in Keychain Access under Jockey. Rebuilds may prompt for Keychain authorization.

### Mac verification
Test saved password login on A against your test SSH server, forget the password and verify it cannot be filled again.

## Console toolbar (1.5)

- **Copy and Paste**. Select terminal text and use Copy or Command-C. Paste with Command-V or Paste. Focus the terminal first when using shortcuts. Pasted newlines may execute immediately.
- **Export**. Save a PNG of the current viewport or a UTF-8 text file of the active buffer including its retained scrollback. Neither option records future output. Check for sensitive information before sharing.
- **Duplicate Session**. Press Command-D, click the toolbar button or right-click a tab. SSH, SFTP and local shells start fresh in a numbered tab. The original tab keeps running. This reuses connection settings. It does not replay commands or copy remote process state, the working directory or scrollback. A serial port stays exclusive to one tab.
- **Version**. The installed version is shown at the bottom left of the sidebar. Click it, or choose Help → About Jockey, for the version and build number.
- **Reconnect**. When a session has disconnected, right-click its tab and choose Reconnect. SSH, SFTP, local and serial tabs connect again in the same tab, below the earlier output. File browser and tunnel tabs start fresh in place. The option is hidden while a session is running and for one-file transfers.
- Existing profiles open as regular SSH connections. Obsolete session settings are ignored.

### Verify on Mac
Open a local shell, run `echo Jockey-test`, select the output, copy, and paste into a text editor. Export both formats and check the marker. Duplicate the shell and verify the process IDs differ with `echo $$`. Check an SFTP duplicate stays in SFTP. Verify that serial tabs allow copy, paste and export with duplication disabled.

## Keys, broadcast and serial

- **SSH keys**. Choose a readable private key under Private on this Mac. Jockey passes its path to SSH and SFTP with IdentitiesOnly=yes. Enter any key passphrase at the OpenSSH prompt. The Keychain password box is for account passwords. Clear the key field to use regular OpenSSH configuration and agent defaults.
- **Send to SSH tabs**. Open at least two SSH tabs, sign in and verify each is at an empty shell prompt. Choose the sidebar action, select individual targets, enter one line and review the exact destinations. By default Jockey sends text without Return. Enable Send Return to run it immediately after review. Try uptime on two test hosts first. Check each tab for output. Jockey cannot detect prompts, disconnected targets or failed commands. Never broadcast secrets. SFTP, SCP, local and serial tabs are excluded.
- **Serial console**. Build with Build.command so the app includes JockeySerial. Plug in a USB serial adapter and select Serial console → Refresh. Pick its /dev/cu.* device and the baud rate specified by your device. Fixed 8N1, no flow control. Press Return if the console is idle. Close the tab to disconnect. No IPMI or graphical KVM support.


## Ask AI (1.18)

New sessions open with the full terminal and no bottom panel. With no text selected, click Ask AI in the top toolbar to open chat. With a selection, it opens an editable review first. Close it with × to restore the terminal and cancel any pending request. Closing the panel keeps this tab’s conversation in memory. Clear removes the selected provider’s conversation. Closing a session discards its chat.

Choose OpenAI, DeepSeek or Claude and use the key icon to save a private API key in macOS Keychain. Send or Return submits a question to the selected provider. Up to four previous question and answer pairs from that tab and provider accompany the question, capped at 12,000 characters. Plain chat does not attach the terminal. To attach selected text or one terminal snapshot, use the dropdown next to Ask AI or the terminal context menu. Review the preview, remove secrets and explicitly send. Original attachments are not automatically resent on following turns. Responses may quote sensitive information. Only share data you have permission to disclose. Provider fees and retention policies apply.

| Provider | Model | API | Key setup |
|---|---|---|---|
| OpenAI | gpt-4.1-mini | Responses with store=false | [OpenAI](https://platform.openai.com/api-keys) |
| DeepSeek | deepseek-flash | Chat Completions | [DeepSeek](https://platform.deepseek.com/api_keys) |
| Claude | claude-haiku-5-5 | Anthropic Messages | [Anthropic](https://platform.claude.com/settings/keys) |

All three modes accept a selected text excerpt or one visible console image. To compare providers, switch providers and explicitly attach the content again. This sends another copy of your data and may incur another charge.

No background screen monitoring, command execution, full desktop capture or folder sync of questions, answers or API keys. Cancellation cannot recall a submitted request.

### Verification on a Mac
Try both actions without a key and check that the key setup prompt appears. Confirm the selection preview excludes unrelated output and that the snapshot excludes other tabs. Close the preview without sending. With your own key and non-sensitive example data, test an answer, copy it and check that no command has been typed into your shell. Run swift test to check payloads and sample responses without making paid requests.


### AI settings (1.35)

Jockey ▸ Settings… (⌘,) ▸ **AI chat** sets the provider new tabs start with, saves or forgets each provider's API key in the Keychain (Settings shows only whether a key is saved and never reads it), and optionally overrides the model name. Leave Model empty for the built-in default. Model names may use letters, digits and `. _ : / -`.
## Color themes
Choose Blue Grey (default), Soft Sage or Warm Stone at the bottom of the sidebar. The selection applies to open tabs and is saved on this Mac. Colors are defined in Sources/Jockey/WorkPalette.swift. Applications running inside the terminal can specify their own ANSI colors. Native macOS controls may also follow system appearance and accessibility settings.

## Session handling (1.14)

Open a host's Edit menu and choose Session handling. Existing and new hosts inherit your SSH configuration unless you choose overrides. When neither the host's Session handling nor your SSH configuration (as reported by `ssh -G`) sets ServerAliveInterval, Jockey adds a default keepalive of 30 seconds with 3 missed probes to SSH, SFTP and SCP. An idle connection otherwise sends nothing, so routers, VPNs and firewalls drop it: the tab freezes and Returns typed meanwhile arrive later as a burst of empty prompts. With the default, a dead connection ends after about 90 seconds with "Timeout, server not responding". The preset sets a 15-second connection timeout, 30-second SSH keepalive and 3 unanswered probes. Save and open a new connection. These host settings follow folder sync and apply to SSH, SFTP and SCP. Earlier clients may drop the new settings when editing hosts.

Connection timeout covers the initial connection and SSH handshake. The keepalive timer requests a reply after a period with no incoming data. An unreachable peer is normally detected in roughly 90 seconds with the preset. A healthy idle session can remain open. Server-enforced logouts, VPN disconnections and computer sleep can still end sessions. This is not automatic reconnection.

**Allow legacy algorithms** in the same panel is for old routers and switches that fail with "no matching key exchange method found", or the same message for a host key type or cipher. For that host only, it adds SHA-1 key exchange, `ssh-rsa` and CBC ciphers after OpenSSH's defaults in SSH, SFTP, SCP, the file browser and tunnels. While it is on, it replaces any KexAlgorithms, HostKeyAlgorithms, PubkeyAcceptedAlgorithms or Ciphers lines in your SSH configuration for that host. These algorithms are weak, so leave it off unless the host needs it.

## Idle sessions

SSH, SFTP and SCP tabs close by themselves after 5 minutes with no typing and no output, so a forgotten tab does not keep a connection open. Choose Never, 5, 15, 30, 60 or 120 minutes from **Idle close** at the bottom of the sidebar or in Settings (⌘,); the setting is saved on this Mac and applies to all hosts. Program output counts as activity, so `tail -f`, `top` or a running copy keep the tab open; SSH keepalive probes do not. A banner appears over the terminal a minute before closing; choose **Keep open** or type anything to reset the timer. Closing ends the connection like Close Session, so unsaved work in a remote editor is lost. Local shells and serial consoles never close automatically. After the Mac sleeps longer than the limit, remote tabs close on wake.

## Scripts

Choose **Scripts ▸ Manage scripts…** in the session toolbar to save named scripts, then pick one from the Scripts menu to type it into the current SSH, local or serial tab. Be at an empty shell prompt first: the text goes to whichever program is in front.

- By default the script is typed and you press Return. **Press Return automatically** runs it as soon as you choose it; those scripts show ⏎ in the menu.
- One line is typed as is, so `cd` or `export` affects the open shell. Several lines are sent as a single `bash -c '…'` command (bash must be installed on the server), so a `sudo` password prompt cannot swallow the following lines and `exit` does not end your session. `cd` and `export` in such a script end with it.
- When sudo asks for a password, use Fill Password.
- Scripts are saved unencrypted in this Mac's preferences and are not synced. Keep passwords out of them.

## Host groups and scrollback

Use the Group field in a host editor to enter a new folder name or choose one that exists. Expand or collapse each group with its chevron. The plus button creates a host in that group. Use the host menu to move an entry. Search displays matches across groups and clearing it restores the previous collapse state.

Scroll with the trackpad or mouse wheel. In full-screen programs such as vi, less or top, scrolling sends the arrow keys, so the cursor or page moves. Programs that turn on mouse support (vim with `mouse=a`, tmux, htop) get real wheel events. Scrollback (Shift-Command-F) opens a frozen view of retained text in the active buffer. Filter lines, jump to Top or Bottom and copy results. To refresh, close and reopen. Full-screen tools may use a separate buffer. Do not copy private output to a shared clipboard.

## Sidebar (1.16)

Use the sidebar button in the title bar or Control-Command-S to hide or show the host list. With no active tab, the welcome view also provides Show Sidebar. Drag the divider to change the width or double-click it to restore 270 points. The sidebar automatically narrows on smaller windows. Both preferences are local to this Mac.

To check the layout on macOS, open a local shell and print its process ID with echo $$. Drag and hide the sidebar, then show it again and verify the same shell is still open. Restart with the sidebar hidden, restore it with the shortcut and check its previous width.

## Session toolbar (1.17)

Copy, Paste, Export, Scrollback, Ask AI, Duplicate Session, Fill Password, Scripts and Close Session share one row directly below the tabs. Narrow windows show icons with tooltips. Fill Password offers the host's own password for connections with a username, and named passwords in every tab. Scripts appears in SSH, local and serial tabs. Scrollback (Shift-Command-F) and Close Session (Shift-Command-W) keep their shortcuts. The saved command bar, suggestions and pinned shortcuts are removed. Previous local command preferences are untouched.

## Toolbar order and selected text (1.19)

Drag a toolbar action onto another to move it to that position. Alternatively, click the sliders icon at the end of the toolbar. Drag rows or use the arrows and choose Done. Restore defaults returns all actions to their original positions. The order is shared across tabs and saved locally.

Highlight an excerpt in the terminal and click Ask AI. The preview starts with “Check this and analyze:” and the selected text. Change the question or redact the excerpt, then choose Send. The reviewed text is quoted in a separate content block. No screenshot or surrounding output is automatically attached. Up to four previous exchanges from the same tab and provider may accompany the question. Clear chat beforehand to omit previous exchanges. An unsent chat draft is preserved. With no selection, Ask AI opens ordinary chat. The dropdown also offers plain chat regardless of selection.

On a Mac, drag Ask AI to the first position and restart. Verify the order, restore defaults and try both a multi-line selection and a blank selection. Cancel the preview and confirm the terminal and chat draft remain unchanged.

