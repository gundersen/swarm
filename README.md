# Swarm

One workspace on Mac, iPhone, and iPad for the coding agents on your machines. Control Antigravity, Claude Code, Codex, and Pi agents in one place, and switch between each agent's chat and its terminal, with images and files in both. Browse and preview the files on your machines, read and edit Markdown, and follow changes with git. Share a Mac's screen to take over the desktop or check what's on it, with the clipboard shared both ways.

Every agent runs in a tmux session on your machines, so an agent keeps working when you close the app or switch devices. Swarm connects over SSH through Tailscale, and your machines run only tmux, your agents, and a few shell commands for Swarm.

Swarm runs on iOS 26 and macOS 26 or later.

**Get started:** [Requirements](#requirements) · [Installation](#installation) · [Push notifications](#push-notifications) · [Troubleshooting](#troubleshooting)

**Using Swarm:** [Sessions and agents](#sessions-and-agents) · [Agent commands](#agent-commands) · [Keyboard shortcuts](#keyboard-shortcuts) · [Keys](#keys) · [Machines](#machines)

## Screenshots

### Mac

<a href="design/readme/full/mac.png"><img src="design/readme/mac.png" alt="Sessions, a Claude Code conversation, and a Markdown file side by side on the Mac"></a>

### iPad

<a href="design/readme/full/ipad.png"><img src="design/readme/ipad.png" alt="Sessions, a Claude Code conversation, and a Markdown file side by side on iPad"></a>

### iPhone

<p>
  <a href="design/readme/full/iphone-sessions.png"><img src="design/readme/iphone-sessions.png" width="24%" alt="Sessions on one Mac, with tags, icons, and a group"></a>
  <a href="design/readme/full/iphone.png"><img src="design/readme/iphone.png" width="24%" alt="A Claude Code conversation"></a>
  <a href="design/readme/full/iphone-files.png"><img src="design/readme/iphone-files.png" width="24%" alt="The session's folder"></a>
  <a href="design/readme/full/iphone-markdown.png"><img src="design/readme/iphone-markdown.png" width="24%" alt="A Markdown file"></a>
</p>

The screenshots come from the app's demo mode, with made-up sessions and files: run `scripts/screenshots.sh`.

## Requirements

The simplest setup is one Mac and your iPhone or iPad: the Mac runs your coding agents, and your phone or iPad connects to it. You can add more Macs or Linux machines during setup or later.

Before you run the installer, have these ready:

1. A Mac on macOS 26 or later with Xcode 27 or later from the Mac App Store. Open Xcode once to finish its first-launch setup, and sign in with a paid Apple Developer account under Xcode › Settings › Accounts. Free Apple accounts can't use iCloud sync, a shared keychain, Live Activities, or push notifications.
2. [Tailscale](https://tailscale.com/download) installed and signed in to the same account on your Mac and your iPhone or iPad. Turn on MagicDNS in the Tailscale admin console so machines answer to short names like `my-mac`.
3. At least one coding agent on the machine that runs your sessions: Antigravity (`agy`), Claude Code (`claude`), Codex (`codex`), or Pi (`pi`). If Antigravity isn't installed on a machine yet, Swarm can install it when you start a new session.
4. Your iPhone or iPad (optional, iOS 26 or later) with a cable for the first install, and Developer Mode turned on under Settings › Privacy & Security › Developer Mode.

## Installation

### 1. Run the installer on your Mac

Open Terminal on your Mac and paste this command:

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/Desert-Ant-Labs/swarm/main/install.sh)
```

If you prefer to clone the repository yourself first:

```sh
git clone https://github.com/Desert-Ant-Labs/swarm.git
cd swarm
./install.sh
```

The installer walks you through everything in order:

- Checks macOS and Xcode, and installs Homebrew, XcodeGen, and tmux if any are missing.
- Picks your Apple signing team and creates a bundle ID prefix for your team automatically.
- Lists the machines on your Tailscale account (with this Mac preselected for a one-Mac setup).
- Helps turn on Remote Login (SSH) on your Mac and sets up SSH keys where needed.
- Builds and opens the Mac app (the first build downloads Swift packages and takes 2-4 minutes), adds its key to your machines, and installs Swarm on your plugged-in iPhone or iPad.

### 2. Allow your iPhone or iPad

1. Open Swarm on your iPhone or iPad.
2. Within a minute, Swarm on your Mac asks to allow the new device. Click Allow.
3. On your iPhone or iPad, tap Check Again.

### Preparing your machines

A sleeping Mac drops off Tailscale. On any Mac that runs your sessions, turn on "Prevent automatic sleeping when the display is off" in System Settings › Energy.

On a Linux machine, install the SSH server and tmux before adding it in the installer:

```sh
sudo apt install openssh-server tmux
```

Make sure the agents you use are on the PATH of your login shell. In a new terminal on the machine, this prints a path for each agent it finds:

```sh
command -v agy claude codex pi
```

### Updating or changing settings

To add a machine, add an iPhone or iPad, or change any setting, run the installer again in your `swarm` folder:

```sh
./install.sh
```

To install a newer build after pulling updates:

```sh
git pull
scripts/install.sh mac
scripts/install.sh device
```

### Optional

To open a session's folder in an editor, install VS Code, Cursor, or Zed, and pick the editor in Settings. To open a folder on another machine, VS Code and Cursor need the Remote - SSH extension.

To use your own monospaced font, set `SWARM_FONT` in `.env` to the font's folder. Git ignores the copy in the app. Without a font, Swarm uses SF Mono.

## Sessions and agents

Each session is a tmux session on one of your machines. Start one in the app, or with `tmux new -s name` in any terminal, and Swarm lists it. Sessions keep running when you close the app.

### Sidebar

- Drag a session to reorder the list.
- Open a session in a window of its own on the Mac and iPad: ⌘-click it, or pick Open in New Window from its menu. Each window shows one session, and picking a session another window shows brings that window forward.
- Right-click or long-press a session to rename, tag, group, hide, end it, or change its notifications.
- A new session goes to the top of the list. A session started from another, with New Terminal Here or an agent's `swarm new`, goes right below that session, in its group.
- A new session with an ended session's name starts clean, without the old one's group, tag, or place in the list.
- On iPad and an unfolded iPhone, drag the sidebar's edge to change its width, or past its narrowest to hide it. Swipe in from the left edge to bring it back.

### Chat

- A session running Antigravity, Claude Code, Codex, or Pi shows as a chat.
- Send messages and images, and queue messages while the agent works.
- Claude Code's suggested reply shows in the empty field. Send it as it is, or press Tab or Space, or swipe right on iPhone and iPad, to edit it first.
- On iPhone and iPad, pull down at the top of a chat to load earlier messages.
- Agents can start sessions of their own and show you files, with the `swarm` command. See [Agent commands](#agent-commands).
- Swarm marks sensitive data in a draft, like street and email addresses, card and bank numbers, and ID numbers, and checks the draft again before it goes out. Tap the shield to swap what it found for placeholders. The check runs on your device, with the Redact model from [Desert Ant Labs](https://desertant.com).

### Files and git

- Read files, Markdown, and images in the session's folder.
- On iPad and an unfolded iPhone, drag the files panel's edge to change its width.
- Edit text and Markdown files. The checkmark saves your edits and shows the file again.
- Download a file from its menu: to Downloads on the Mac, and to the share sheet on iPhone and iPad.
- See uncommitted changes, a file's history, and the diff of every commit.

### Agent commands

Swarm puts a `swarm` command on each machine, and a skill that teaches agents to use it: in `~/.claude/skills/swarm` for Claude Code and in `~/.agents/skills/swarm` for Antigravity, Codex, and Pi. Swarm installs both again each time it launches, so they stay current. Agents use the command when you ask, in your own words, such as "start a session for the tests", "open the report in Files", or "what is the agent on studio doing?".

| Command | What it does |
| --- | --- |
| `swarm new <name> [-d dir] [-g group] [command…]` | Starts a session below the agent's session, in its group unless `-g` names another |
| `swarm close <name>` | Ends a session the agent started with `swarm new` |
| `swarm group <name> [group]` | Puts a session in a group, or takes it out without one |
| `swarm list` | Lists the sessions with their command, folder, and group |
| `swarm read <name> [lines]` | Prints a session's screen, the last 60 lines by default |
| `swarm send <name> <text>` | Types text into a session and presses Return |
| `swarm open <path>` | Opens a file or folder in the agent's session's Files panel on your devices, within a second |
| `swarm notify <text>` | Pushes text to your phone, titled with the agent's session, such as when you ask "tell me when the training run finishes". Needs [push notifications](#push-notifications) |
| `swarm hosts` | Lists your machines, whether each answers, and how many sessions it runs |
| `swarm list --all` | Lists the sessions on every machine, each named `machine/name` |
| `swarm usage [--all] [--json]` | Prints Claude's and Codex's plan usage on the machine, or on every machine with `--all`, and when each window resets. In a terminal, a window turns orange from 80% and red from 95%, as in the app |

An agent closes only the sessions it started, and reads or types into another session only when you ask it to. To see the commands, run this on a machine:

```sh
~/.cache/swarm/bin/swarm
```

#### On another machine

Name the session with its machine, such as `studio/api`, or add `--host studio` after the command. That works for `new`, `close`, `group`, `list`, `read`, `send`, and `usage`:

```sh
swarm read studio/api
swarm new tests --host studio
```

The machines can't reach each other, so the command asks Swarm, which already signs in to every machine. The request goes in `~/.cache/swarm/commands`, a device with Swarm open runs it on the other machine, and the answer comes back in `~/.cache/swarm/replies` within a few seconds.

Swarm runs only these commands, on machines you added, with each name and text quoted. When Swarm isn't open on any device, the command says so after 15 seconds. Sessions on the agent's own machine don't need Swarm open.

On a Mac, `swarm` and `swarm-push` are Swift programs from `host/SwarmTools`, which `scripts/build.sh` builds for Apple silicon and Intel and puts in the app. Swarm uploads them only when they changed. Other machines, such as Linux, get a shell script and a Perl script that do the same.

### Keyboard shortcuts

| Keys | Action |
| --- | --- |
| ⌘1 to ⌘9 | Open one of the first nine sessions |
| ⌘T | Switch between the chat and the terminal |
| ⌘O | Open the session's folder |
| ⌘K | Open the command panel |
| ⌘W | End the selected session, or close the window when more than one shows sessions |
| ⌘D | Move the session to a new window |
| ⌘-click | Open a session in a new window, from the list |
| ⌥⌘N | Open a new window |
| ⌘/ | Show every shortcut |

## Keys

Each device signs in with its own key:

- On iPhone, iPad, and Mac, the device makes the key in its Secure Enclave. The key can't be copied off the device.
- On each machine, the key is one line in `~/.ssh/authorized_keys`, named after the device.
- The key works only from your tailnet. The key can't forward your SSH agent, and can only open a tunnel to screen sharing.

```
from="100.64.0.0/10,…",no-agent-forwarding,… ecdsa-sha2-nistp256 AAAA… swarm 2026-12-01 Sam's iPhone
```

### Adding a device

A new device puts its public key in iCloud Drive. A device with access asks you to allow the new device, then adds the key to every machine. Only public keys go to iCloud.

If no other device has access yet, tap Add by hand and then Copy Key on the new device. Then run on your Mac:

```sh
scripts/keys.sh add "<key>"
```

To add this Mac's key to a new machine:

```sh
HOSTS=machine scripts/keys.sh add
```

### Listing and revoking

Revoke a device in Settings › Devices, or in the `swarm` folder on your Mac:

```sh
scripts/keys.sh list
scripts/keys.sh revoke "Sam's iPhone"
```

### Host keys

The setup script copies each machine's host key from your `known_hosts` into the build. The apps then refuse a machine whose host key changed. To copy the host keys again, run this and rebuild:

```sh
scripts/keys.sh pin
```

For a machine without a copied host key, Swarm trusts the first host key the machine shows.

## Machines

The setup script sets up each machine you pick. To set up a machine later, or to check a machine:

```sh
scripts/install-host.sh you@machine   # adds the hooks that report Claude's usage and push to your phone
scripts/check-host.sh you@machine     # checks a machine and changes nothing
```

### What Swarm keeps on a machine

What Swarm can't rebuild is in `~/.local/state/swarm`:

| Path | What it holds |
| --- | --- |
| `state.log` | The sessions you've read and tagged, and the groups agents set |
| `push` | Your phones' push tokens and settings |
| `host` | The machine's name |

Everything else is in `~/.cache/swarm`, and is safe to delete:

| Path | What it holds |
| --- | --- |
| `bin` | The `swarm` and `swarm-push` commands. Swarm puts them back within seconds of its next scan |
| `commands`, `replies` | The commands agents send the app, and Swarm's answers |
| `push-state` | What the push hooks keep between events |
| `push.log` | The pushes that failed |
| Usage reports and images | Claude's usage reports and the images you send. Swarm deletes them after 30 days |

### Previews

To preview 3MF files, install `unzip` on the machine. To preview `.scad` files, install OpenSCAD.

## Push notifications

Your machines push to your iPhone or iPad when Claude Code needs you, while Swarm is closed, and when an agent finishes if you want that too. Each machine sends its own pushes with your APNs key, so no server sits in between. Pushes work with Claude Code; Antigravity, Codex, and Pi don't have the hooks yet.

While the Live Activity shows, your machines also wake Swarm in the background so it shows the newest message. The wake is a silent push with nothing about your sessions in it: Swarm reads them itself. The machine with the key sends at most one every 5 minutes per phone.

Before you start, Swarm runs on your iPhone or iPad and shows your sessions. If it doesn't yet, follow [Installation](#installation) first. Apple sends pushes only to apps signed by a paid developer account, the one from [Requirements](#requirements).

You set this up once. Each step says where to run it.

### 1. Make an APNs key

The key lets your machines send pushes through Apple's push service, APNs. Make it in your browser.

Open [Certificates, Identifiers & Profiles › Keys](https://developer.apple.com/account/resources/authkeys/add) and sign in with your developer account. Name the key, such as Swarm, and check Apple Push Notifications service (APNs). Under Configure, pick Sandbox & Production and Team Scoped. Save, then click Continue and Register.

Click Download. Apple lets you download the key only once, so keep the file. It lands in Downloads as `AuthKey_ABC123DEFG.p8`, where `ABC123DEFG` is your Key ID.

### 2. Find your Team ID

Your Team ID is the 10 characters under [Membership details](https://developer.apple.com/account#MembershipDetailsCard).

### 3. Put the key on one machine

With one Mac, that's your Mac. If you downloaded the key on another Mac, copy it to that machine's Downloads first:

```sh
scp ~/Downloads/AuthKey_ABC123DEFG.p8 machine:Downloads/
```

Open Terminal on the machine. Set your own Key ID and Team ID:

```sh
KEY_ID=ABC123DEFG
TEAM_ID=XYZ987TEAM
```

Then, in the same window, move the key into place and write its config:

```sh
mkdir -p ~/.config/swarm/apns
chmod 700 ~/.config/swarm ~/.config/swarm/apns
mv ~/Downloads/AuthKey_$KEY_ID.p8 ~/.config/swarm/apns/
printf 'KEY_ID=%s\nTEAM_ID=%s\nKEY=AuthKey_%s.p8\n' "$KEY_ID" "$TEAM_ID" "$KEY_ID" > ~/.config/swarm/apns/config
chmod 600 ~/.config/swarm/apns/*
```

The key can push to every app on your team, so keep it on that one machine and out of any repo. Git ignores `*.p8` files here, in case one lands in the folder.

### 4. Point your other machines at it

Skip this step with one machine. Each other machine sends its pushes through the machine with the key. Open Terminal on each other machine and run this, with the name of the machine that has the key in place of `keymachine`:

```sh
mkdir -p ~/.config/swarm/apns
echo RELAY=keymachine > ~/.config/swarm/apns/config
ssh keymachine true
```

The `ssh` line has to finish without asking for a password. If it asks, copy your key to the machine with the key:

```sh
ssh-copy-id keymachine
```

If `ssh-copy-id` finds no key, make one first, pressing Return at each question, then run `ssh-copy-id` again:

```sh
ssh-keygen
```

### 5. Add the Claude Code hooks

The hooks tell the machine when Claude Code needs you or finishes. The setup script added them to the machines you picked. For a machine you added later, or to check one, run this in the `swarm` folder on your Mac, with your user and machine names:

```sh
scripts/install-host.sh you@machine
```

Running it again changes nothing that's already there. Claude Code reads its hooks only when a session starts, so restart sessions that were already running.

### 6. Allow notifications on the phone

Open Swarm and tap Allow when it asks to send notifications. If you tapped Don't Allow, turn them on in the iPhone's Settings › Apps › Swarm › Notifications. Keep Swarm open for a minute: it leaves the phone's push address on each machine it reaches.

If you installed Swarm before it had push notifications, install a new build first. Connect the phone to your Mac with a cable, unlock it, and run this in the `swarm` folder:

```sh
scripts/install.sh device
```

### 7. Send a test push

Open Terminal on a machine and run:

```sh
~/.cache/swarm/bin/swarm-push --test
```

To test another machine from your Mac:

```sh
ssh you@machine ~/.cache/swarm/bin/swarm-push --test
```

Each phone gets a line that starts with `ok`, and the phone shows a push from Swarm. A line that starts with `FAIL` says why. See [No pushes](#no-pushes).

### Signing

You don't change anything in Xcode. Automatic signing turns on push for the app. If a build fails with a signing error about push, turn on Push Notifications for the app's identifier under [Identifiers](https://developer.apple.com/account/resources/identifiers/list).

A build from your Mac gets pushes from Apple's test servers, and a TestFlight or App Store build from the live ones. The phone tells each machine which to use.

### Choosing what you get

Choose in Settings › Notifications. The settings belong to each device: the phone keeps its own, and each machine applies the phone's settings before sending.

| Setting | What it does |
| --- | --- |
| Notify on This iPhone | Turns everything on the phone on or off |
| Notify on This Mac | The Mac's own alerts. Off to start with |
| When a Session Finishes | Off to start with. Quietly puts it in Notification Center without a banner or sound. With Banner shows it |
| Not While You're Typing | Skips pushes for a session someone typed in during the last 45 seconds |
| When Claude's Plan Reaches | Pushes once when a plan window on a machine reaches 80, 90, or 95% (95% to start with), until that window resets |

To change what one session sends, open the session's menu and pick Notifications.

### How pushes behave

A session that needs you comes with a banner. Each push carries the session's name and replaces the session's last one, so each session keeps one notification. Only one push a minute makes a sound. Tap a push to open its session in the chat, at the message it's about.

A finished push waits 30 seconds, and doesn't go if the session gets a new prompt or asks for something in the meantime.

The phone gets no push for the session it shows. While Swarm is open on a session, the phone tells that session's machine every 10 seconds, and the machine skips pushes for it. When you leave Swarm or lock the phone, pushes come again within 20 seconds.

The plan push comes with the next prompt or reply after the window gets there, since the machine checks on each of Claude Code's events.

Each phone is one file in the machine's `~/.local/state/swarm/push`, with that phone's settings and the session it shows. When Apple reports the app gone from a phone, the machine deletes that phone's file.

### Live Activity

On iPhone, the Live Activity shows the sessions that wait for you, replies you haven't read, and what working sessions wrote in the last 10 minutes, each with its latest reply. A session with nothing new stays off it. Pick what it shows in Settings › Notifications. If you closed it, Show Live Activity there brings it back.

## Troubleshooting

### Unreachable machine

On your Mac, run:

```sh
ssh you@machine
```

If the command fails, check that Tailscale runs on both and that Remote Login is on. If ssh asks for a password, copy your key to the machine:

```sh
ssh-copy-id you@machine
```

### "Allow this iPhone" after setup

A machine doesn't have the iPhone's key yet. Allow the iPhone in Settings › Devices on your Mac, or add the key by hand, as in [Keys](#keys). To add your Mac's key to the machine, run this in the `swarm` folder:

```sh
HOSTS=machine scripts/keys.sh add
```

### No request on the Mac

The Mac checks for new devices once a minute, while Swarm is open. Both devices need iCloud Drive on, signed in to the same Apple Account.

### No pushes

Check the Push row in Settings › Notifications on the phone. It says when iOS keeps Swarm's notifications off, and offers to turn them on.

Then send a test push on the machine. It names each phone and why a push failed:

```sh
~/.cache/swarm/bin/swarm-push --test
```

With no phones listed, open Swarm on the phone while it can reach the machine.

The pushes from Claude Code that failed are in the machine's log:

```sh
tail ~/.cache/swarm/push.log
```

If Claude Code's settings lack the hooks, add them from the `swarm` folder on your Mac, then restart running sessions, since Claude Code reads hooks when a session starts:

```sh
scripts/install-host.sh you@machine
```

### No Apple Development certificate

Open Xcode › Settings › Accounts, select your Apple Account, click Manage Certificates, then click `+` and pick Apple Development. Run `./install.sh` again.

### Unavailable device or Developer Mode

Connect the iPhone or iPad with a cable, unlock it, and tap Trust. Turn on Developer Mode under Settings › Privacy & Security › Developer Mode (the device restarts once). If Xcode still doesn't see the device, open Xcode › Window › Devices and Simulators once, wait for preparation to finish, and run `scripts/install.sh device`.

### Signing errors

Run `./install.sh` and pick your team. The installer sets a unique `SWARM_BUNDLE_PREFIX` for your team automatically so the bundle IDs and iCloud container belong to your account. If you edited `.env` by hand, make sure `SWARM_BUNDLE_PREFIX` is set to your own reverse-domain prefix and run `scripts/setup.sh`.

## Setup without the setup script

Copy `.env.example` to `.env` and fill in the values. Each setting in `.env.example` has a one-line comment. Then build and install:

```sh
cp .env.example .env
scripts/setup.sh --install
```

## Development

```sh
scripts/build.sh sim       # or ipad, device, mac
scripts/install.sh mac     # builds, then replaces ~/Applications/Swarm.app
```

XcodeGen generates `Swarm.xcodeproj` from `project.yml`, so change the project in `project.yml`, not in Xcode. To run several builds at once, give each build its own folder: `DERIVED=.build/dd-mine scripts/build.sh mac`.

### Commit hooks

The repo is public, so install the hooks before you commit:

```sh
scripts/hooks/install.sh
```

The pre-push hook checks every commit you're about to push, and stops the push if one adds a key, an API token, an SSH public key, a Tailscale address or name, or a file that stays on your Mac, such as `.env`. It also checks each commit message against [AGENTS.md](AGENTS.md). It catches commits made with `--no-verify`, by an agent, or in a rebase. The pre-commit and commit-msg hooks run the same checks earlier, as you commit.

To keep your own details out too, such as your machines' names and your email, add a line for each to `.git/info/private-words`. Git doesn't commit anything in `.git`.

### Packages

Every package the app uses, including the packages those pull in, is locked to an exact commit in `Package.resolved`. The build scripts build only those commits, so a moved tag or a new release can't change what you build. A wrong or missing commit stops the build.

To update the packages, change the versions in `project.yml` if you need to, then run:

```sh
scripts/update-packages.sh
```

The script resolves the newest versions those allow and writes their commits to `Package.resolved`. Review the change before you commit it:

```sh
git diff Package.resolved
```

Read [ARCHITECTURE.md](ARCHITECTURE.md) before you change the code. ARCHITECTURE.md describes the folders and how data moves between them. One tmux server on each machine runs every agent there, so a wrong tmux command can stop every session on that machine.

## License

Swarm is under the [MIT License](LICENSE). The packages in `Packages/` keep their own MIT licenses.

The personal data check uses the Redact model through the Desert Ant SDK ([desert-ant-core](https://github.com/Desert-Ant-Labs/desert-ant-core)), which is under the [Desert Ant Labs Source-Available License](https://license.desertant.com), not MIT.
