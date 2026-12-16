<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/hero-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="./assets/hero-light.svg" />
  <img alt="Dotfiles — One Nix flake for every machine I use." src="./assets/hero-light.svg" width="640" />
</picture>

<p>
  <a href="https://www.migueltaibo.com/dotfiles"><strong>Read more</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/mtaibo/tpcloud">TPCloud</a> &nbsp;·&nbsp;
  <a href="https://github.com/mtaibo/tphome">TPHome</a>
</p>

A single Nix flake keeping my MacBook Air (`nix-darwin`), NixOS Hyprland desktop and laptop, and Raspberry Pi 5 home server in sync. All four machines share the same shell, editors and CLI tools, and any of them rebuilds declaratively with one `update` command.

## Why Nix

Setting up machines by hand guarantees drift. With Nix flakes and Home Manager, every system is versioned code:

- **Reproducible** — a fresh or wiped machine comes back identically with one command.
- **Shared modules** — shell, Neovim, VS Code, languages and AI tooling live in one place and compose per host.
- **Versioned** — `flake.lock` pins every dependency, and every change is an atomic commit I can roll back.
- **Two commands everywhere** — `update` rebuilds whichever host I'm on; `pull` updates this repo and every GitHub repo in `~/workspace` in parallel without stashing.

## Hosts

| Host | Role | Platform |
|---|---|---|
| **[`macbook`](hosts/macbook/)** | Daily driver: `nix-darwin` + Home Manager, Kitty (`Cmd+K` fullscreen), Chrome, Colima/Docker, Swift/XcodeGen tooling, Rosetta and Blender MCP. | `macOS · aarch64` |
| **[`desktop`](hosts/desktop/)** | Main PC: NixOS-only Hyprland on Wayland themed by Stylix, frosted-glass Waybar/eww popups, Quickshell wallpaper picker, NVIDIA + VRR, silent black boot and EAC gaming. | `NixOS · x86_64` |
| **[`laptop`](hosts/laptop/)** | NixOS workstation mirroring `desktop` with Secure Boot via Lanzaboote, PRIME GPU offload and a custom USB installer ISO ([`hosts/installer`](hosts/installer/)). | `NixOS · x86_64` |
| **[`tphome`](hosts/tphome/)** | Raspberry Pi 5 hosting [TPCloud](https://github.com/mtaibo/tpcloud) and [TPHome](https://github.com/mtaibo/tphome): standalone Home Manager for Zsh/Neovim, Tailscale, dnsmasq, Samba and GitHub SSH keys. | `Raspberry Pi OS · aarch64` |

## What's inside

| Area | Stack |
|---|---|
| **Shell & Terminal** | Zsh (autosuggestions, syntax highlighting), Starship, fastfetch · Kitty (SF Mono on macOS, FiraCode Nerd Font on Linux) |
| **Editors** | Neovim (LazyVim configured for C/C++, Java, OCaml with LSP/debugger/VS Code keymaps) · VS Code (declarative extensions) |
| **CLI & AI** | `eza`, `bat`, `git`, `gh`, `pull` · Claude Code, Antigravity CLI, OpenCode |
| **Languages** | Rust (`rustup`), Node.js, Java 21 + Maven, OCaml + opam |
| **Linux Desktop** | Hyprland, Stylix, Waybar, eww popups (media, LEDs, Bluetooth, audio), Quickshell + `swww` + `matugen`, Vicinae, hyprlock, dunst, custom QML SDDM, PipeWire, Lanzaboote |

## Architecture

```
flake.nix
├── darwinConfigurations.macbook  ──▶ hosts/macbook  ─┐
├── nixosConfigurations.desktop   ──▶ hosts/desktop  ─┤
├── nixosConfigurations.laptop    ──▶ hosts/laptop   ─┼─▶ modules/home (shared)
└── homeConfigurations.tphome     ──▶ hosts/tphome   ─┘   shell + nvim subset
```

Each host defines hardware and platform specifics and imports shared Home Manager modules from [`modules/home/`](modules/home/). Plain dotfiles live in [`assets/`](assets/) and are symlinked into `~/.config` so they remain directly editable; Linux workstations also import [`modules/nixos/`](modules/nixos/) and [`modules/home/desktop/`](modules/home/desktop/) so Stylix themes Hyprland and its companions from a single palette.

| Machine | What `update` runs |
|---|---|
| `macbook` | `sudo darwin-rebuild switch --flake ~/Dotfiles#macbook` |
| `desktop`, `laptop` | `sudo nixos-rebuild switch --flake ~/dotfiles` |
| `tphome` | `home-manager switch --flake ~/dotfiles#tphome` |

## How to run

Requires [Nix](https://nixos.org/download) with flakes enabled.

```bash
git clone https://github.com/mtaibo/dotfiles ~/dotfiles

# macOS
sudo darwin-rebuild switch --flake ~/dotfiles#macbook

# NixOS
sudo nixos-rebuild switch --flake ~/dotfiles#desktop
```

### USB installer ISO (laptop)

```bash
nix build .#installer
sudo dd if=result/iso/*.iso of=/dev/<usb> bs=4M
```

Boot via UEFI (Secure Boot off), connect with `nmtui` and run `sudo instalar-laptop` to partition free space, generate host hardware/GPU configs, enroll Secure Boot keys (`sbctl`) and run `nixos-install`.

### Raspberry Pi bootstrap

```bash
curl -fsSL https://raw.githubusercontent.com/mtaibo/dotfiles/main/install-rpi.sh | bash
```

Sets the hostname, installs Nix and Tailscale, applies `homeConfigurations.tphome`, clones this repo and switches the default shell to Zsh.

> Personal configuration tailored to my usernames, hostnames and hardware — fork and adapt to your own machines.

---

<sub>Part of <a href="https://www.migueltaibo.com">migueltaibo.com</a> &nbsp;·&nbsp; <a href="https://github.com/mtaibo">GitHub</a> &nbsp;·&nbsp; <a href="https://github.com/mtaibo/tpcloud">TPCloud</a> &nbsp;·&nbsp; <a href="https://github.com/mtaibo/tphome">TPHome</a></sub>
