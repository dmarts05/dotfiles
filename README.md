# Hyprland dotfiles

My Arch Linux and CachyOS workstation setup. The installer configures a Hyprland
desktop, installs development tools and keeps the same checkout usable on
personal and work machines.

**Desktop** · Hyprland · UWSM · Waybar · Tofi · Mako · SwayOSD

**Daily tools** · Foot · Zsh · Neovim · Thunar · Helium · Codex

[Installation](#installation) · [Profiles](#profiles) · [Maintenance](#maintenance) · [Shortcuts](#desktop-shortcuts) · [Backups](#encrypted-backups) · [Troubleshooting](#troubleshooting)

## Installation

Start with an installed Arch Linux or CachyOS system, a regular user with
`sudo` access, Git and an internet connection. If your repositories don't
provide `paru`, install it first. The installer uses `pacman` to bootstrap
`paru` when it's missing.

Clone the repository somewhere permanent. The installer links files in your
home directory back to this checkout.

```sh
git clone https://github.com/dmarts05/dotfiles.git ~/Projects/dotfiles
cd ~/Projects/dotfiles
./install.sh --dry-run
```

> [!IMPORTANT]
> This is a personal configuration. Before applying it, review the
> [Git identity, groups and services](lib/system.sh), [monitor layout](stow/hypr/.config/hypr/lib/profiles.lua)
> and [system files](replace/etc/). Back up anything you want to keep. A full
> run can replace files in your home directory and under `/etc`, change your
> login shell to Zsh, enable greetd and set an existing Limine timeout to one second.

Review the [base packages](packages.txt) and, if applicable, the
[work packages](packages-work.txt). The installer skips interactive AUR build
reviews. Enabling multilib also triggers a system upgrade.

Choose **one** first run. Run the script as your regular user. It requests
`sudo` when needed.

| Machine | Preview | Apply |
| --- | --- | --- |
| Personal | `./install.sh --personal --dry-run` | `./install.sh --personal` |
| Work | `./install.sh --work --dry-run` | `./install.sh --work` |

Log out and back in after changes to your shell or groups. The included
greetd configuration launches Hyprland through UWSM.

## Profiles

The installer makes two independent choices. **Mode** determines which tools
and Codex settings you use. **Device** determines hardware configuration.

### Personal and work modes

| Setting | Personal | Work |
| --- | --- | --- |
| Packages | Base list | Base and work lists |
| Plain `codex` in Zsh | Personal profile | Work profile |
| Tailscale | Installed, activation manual | Installed, activation manual |
| Cloudflare WARP | Service left untouched | Installed, enabled and started |

A new machine defaults to personal. Successful full runs and explicit mode
selections save the choice in `~/.config/dotfiles/profile`. This includes
commands such as `./install.sh --work --only packages`. Dry runs never save it.

Switching to `--personal` stops managing work packages and WARP. Installed
tools, credentials and running services remain in place.

### Hardware detection

The installer checks for a VM first, then a laptop chassis or battery.
Use `--device desktop`, `--device laptop` or `--device vm` to override detection
for one run.

| Device | Configuration |
| --- | --- |
| Desktop | Two 1920×1080 displays at 165 Hz on DP-2 and DP-3 |
| Laptop | Preferred display mode, automatic placement and scaling, auto-cpufreq in place of power-profiles-daemon |
| VM | Desktop display configuration, QEMU guest agent, SPICE and QXL packages |

On physical machines with an NVIDIA GPU, the installer also selects NVIDIA
drivers, utilities and the container toolkit. To adapt the desktop layout,
check connector names with `hyprctl monitors` and edit the [display profiles](stow/hypr/.config/hypr/lib/profiles.lua).

## Maintenance

From the checkout, pull the latest changes and preview what the installer
would do with the saved mode.

```sh
git pull --ff-only
./install.sh --dry-run
./install.sh
```

Linked configuration files reflect changes to the checkout immediately.
The preview covers installer actions. It cannot preview or undo a Git pull.

| Command | What it does |
| --- | --- |
| `./install.sh --only packages` | Install missing packages from the selected lists and hardware requirements |
| `./install.sh --only applications` | Install or verify Sunbird and Codex CLI |
| `./install.sh --only dotfiles` | Refresh Codex profiles, Stow links, application appearance and the Hyprland workspace plugin |
| `./install.sh --only appearance` | Apply Spotifast and Zapfast appearance preferences while preserving other local settings |
| `./install.sh --only codex` | Refresh Codex profiles and the personal list of disabled user skills |
| `./install.sh --only system` | Apply Git, home folders, Thunar bookmarks, groups, shell, services, system files, virtualization and boot settings |
| `./install.sh --upgrade` | Request package, application and plugin updates during the run |
| `./install.sh --help` | Show all supported options |

Combine `--only` with `--dry-run` to inspect one section. For unattended runs,
`--non-interactive` requires non-interactive sudo access for privileged tasks.

## Desktop shortcuts

| Keys | Action |
| --- | --- |
| `Super` + `Enter` | Open Foot |
| `Super` + `Space` | Launch an application with Tofi |
| `Super` + `F` / `B` | Open Thunar / Helium |
| `Super` + `C` / `V` | Close the focused window / toggle floating |
| `Super` + arrows or `H J K L` | Move focus |
| `Super` + `Ctrl` + arrows | Move the focused window |
| `Super` + `Shift` + arrows | Resize the focused window |
| `Super` + `1–9` | Switch workspace on the current monitor |
| `Super` + `Shift` + `1–9` | Move the window to another workspace without following it |
| `Print` / `Shift` + `Print` / `Ctrl` + `Print` | Capture a region / window / display |
| `Super` + `Q` | Open the power menu |

See the [full bindings](stow/hypr/.config/hypr/modules/bindings.lua) and
[application commands](stow/hypr/.config/hypr/lib/commands.lua) to customize them.

## Codex profiles

Open a new Zsh session after installation. Use `codex` for the machine default,
`codex-work` or `codex-personal` for a single session, or pass an explicit
`--profile`. The Zsh wrappers pass `--no-daemon` because profiles require
embedded mode. Management commands such as `codex login` use the shared account.
Both profiles share [model and UI defaults](lib/codex-defaults.toml), login and
history. The work profile keeps your integrations. The personal profile
disables apps, plugins, hooks and detected user skills. Run
`./install.sh --only codex` after adding skills to refresh that list.
Trusted project settings and managed
workspace policies can override profile defaults.

## Encrypted backups

Both Codex and Helium use the same archive format. The installer compresses
with Zstandard and encrypts with `age`. Keep your passphrase safe. Both tools
are base packages. Choose a new file outside this repository and the application
directory. Exports never overwrite an existing file.

Export previews need no passphrase. Imports, including previews, require an
interactive terminal. The installer authenticates the archive, checks the
application, paths and checksums, and stages files privately before applying
changes. Only restore trusted backups.

### Codex work configuration

Export on the source machine, transfer the archive privately, then preview
and apply it on the destination. The scoped import requires `python-tomlkit`
and selects work mode on success.

```sh
./install.sh --export-codex-work ~/codex-work.tar.zst.age

./install.sh --work --only codex --import-codex-work ~/codex-work.tar.zst.age --dry-run
./install.sh --work --only codex --import-codex-work ~/codex-work.tar.zst.age
```

**Import replaces the work profile and managed skill files.** It backs up
changed and removed files under `~/.local/state/dotfiles/backups/`. Existing
personal and shared configuration, login, history and project trust stay local.

The export includes plugin activation settings, supported MCP definitions,
skill preferences and portable Markdown, Python and shell files in non-hidden
skill directories under `~/.codex/skills`. It excludes MCP headers and
environment values. Review custom skills for embedded secrets. Plugin
installations and authentication remain local.

### Helium browser

> [!WARNING]
> Import replaces **every** destination profile without keeping a backup.
> This also removes existing passwords and other data excluded from the archive.
> Save anything you need separately before importing.

Close Helium on both machines. Install the same or a newer version on the
destination and allow enough disk space for both the current and staged
profiles. These standalone commands leave the saved installer mode unchanged.

```sh
./install.sh --export-helium ~/helium.tar.zst.age
./install.sh --import-helium ~/helium.tar.zst.age --dry-run
./install.sh --import-helium ~/helium.tar.zst.age
```

The archive contains all standard user profiles, preferences, bookmarks,
history, search engines, extensions and their settings. Open tabs and windows
are best effort. Browser passwords, cookies, site storage, passkeys, payment
and autofill records, and caches are excluded. Sign in again after restoration.
Extensions can store their own tokens. Keep the archive private and only
restore trusted backups.

## Troubleshooting

| Installer output | What to do |
| --- | --- |
| Deferred appearance settings | Close the listed apps and run `./install.sh --only appearance`. |
| Partial check | Read the task detail. Some checks need installed dependencies or access to privileged files. |
| Hyprland display errors | Run `hyprctl configerrors` and `hyprctl monitors`. If the monitor link was just repaired, run `hyprctl reload`. |
| Conflict | Resolve the reported issue before retrying. The installer preserves local changes to the workspace plugin. |
| Failed | Check the task's exit code and source location. Earlier changes may already have been applied. |

A completed run returns `0` for success, `1` for failures and `2` for conflicts.
Invalid options also return `2`. Deferred tasks and partial checks can appear
on a successful run. Set `NO_COLOR=1` for plain output.

## Repository layout and tests

| Path | Contents |
| --- | --- |
| [install.sh](install.sh) | Command-line options and task order |
| [lib/](lib/) | Package, system, profile, linking and backup helpers |
| [stow/](stow/) | Application configuration linked into the home directory |
| [replace/etc/](replace/etc/) | System files copied into place |
| [tests/](tests/) | Installer, profile and encrypted archive regression tests |

Run from the repository root with the base dependencies installed. The tests
use temporary homes and disposable profiles.

```sh
bash tests/installer.sh
bash tests/profiles.sh
python3 tests/backups.py
```
