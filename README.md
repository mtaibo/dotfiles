<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/hero-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="./assets/hero-light.svg" />
  <img alt="Dotfiles: One Nix flake for every machine I use." src="./assets/hero-light.svg" width="840" />
</picture>

<p>
  <a href="https://www.migueltaibo.com/dotfiles"><strong>migueltaibo.com/dotfiles</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/mtaibo/tpcloud">TPCloud</a> &nbsp;·&nbsp;
  <a href="https://github.com/mtaibo/tphome">TPHome</a>
</p>

A single Nix flake keeping my MacBook Air (`nix-darwin`), NixOS Hyprland desktop and laptop, and Raspberry Pi 5 home server in sync. All four machines share the same shell, editors and CLI tools, and rebuild declaratively with one `update` command.

<p>
  <sub>
    <strong>Contents</strong> &nbsp;·&nbsp;
    <a href="#why-i-built-it">Why I built it</a> &nbsp;·&nbsp;
    <a href="#what-it-does">What it does</a> &nbsp;·&nbsp;
    <a href="#architecture">Architecture</a> &nbsp;·&nbsp;
    <a href="#how-it-was-built">How it was built</a> &nbsp;·&nbsp;
    <a href="#how-to-run">How to run</a>
  </sub>
</p>

## Why I built it

Configuring machines by hand guarantees drift. With Nix flakes and Home Manager, every system lives in versioned code.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/why-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="./assets/why-light.svg" />
  <img alt="Why Dotfiles uses Nix: reproducible machines, shared modules, pinned and reversible, two daily commands." src="./assets/why-light.svg" width="840" />
</picture>

For desktop screenshots and the full system tour, see [migueltaibo.com/dotfiles](https://www.migueltaibo.com/dotfiles).

## What it does

One `flake.nix` builds four distinct machines from shared modules, theming the entire Linux desktop from a single Stylix palette while keeping macOS and the Raspberry Pi aligned.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/flow-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="./assets/flow-light.svg" />
  <img alt="How Dotfiles works: flake.nix defines four hosts over shared Home Manager and NixOS modules applied with update." src="./assets/flow-light.svg" width="840" />
</picture>

<br/>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/pillars-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="./assets/pillars-light.svg" />
  <img alt="Dotfiles hosts: macbook, desktop, laptop and tphome." src="./assets/pillars-light.svg" width="840" />
</picture>

## Architecture

Each host imports shared user tooling from `modules/home/` (Zsh, Starship, unified Kitty and Firefox, LazyVim, Rust, Java, OCaml, Claude and Antigravity), while Linux workstations layer `modules/nixos/` and `modules/home/desktop/` on top and keep hardware-specific modules inside `hosts/<name>/`. The custom commands (`update`, `goto`, `desktop`, `mac`, `crc`, `status`, `pull`, `gta6`…) live in `tools/`, one folder each; `help` lists and explains them. Plain configs and Lua files in `assets/` are symlinked directly into `~/.config`.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/architecture-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="./assets/architecture-light.svg" />
  <img alt="Dotfiles repository layout across flake.nix, hosts, modules, assets and install-rpi.sh." src="./assets/architecture-light.svg" width="840" />
</picture>

<p>
  <sub>
    <strong>Browse</strong> &nbsp;·&nbsp;
    <a href="flake.nix">flake.nix</a> &nbsp;·&nbsp;
    <a href="hosts/">hosts</a> &nbsp;·&nbsp;
    <a href="modules/common/">modules/common</a> &nbsp;·&nbsp;
    <a href="modules/home/">modules/home</a> &nbsp;·&nbsp;
    <a href="modules/nixos/">modules/nixos</a> &nbsp;·&nbsp;
    <a href="modules/darwin/">modules/darwin</a> &nbsp;·&nbsp;
    <a href="tools/">tools</a> &nbsp;·&nbsp;
    <a href="assets/">assets</a>
  </sub>
</p>

## How it was built

Started in May 2026 and evolved across 460+ commits from basic shell dotfiles into a full multi-host Nix flake covering Apple Silicon, dual-boot and later NixOS-only desktop hardware (NVIDIA VRR, EAC gaming, Lanzaboote Secure Boot, custom USB ISO) and a headless Raspberry Pi, iterated with Claude and Antigravity.

## How to run

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/run-mac-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="./assets/run-mac-light.svg" />
  <img alt="01 Workstations: clone and switch macOS or NixOS hosts." src="./assets/run-mac-light.svg" width="840" />
</picture>

```bash
git clone https://github.com/mtaibo/dotfiles ~/dotfiles && sudo darwin-rebuild switch --flake ~/dotfiles#macbook
```

```bash
sudo nixos-rebuild switch --flake ~/dotfiles#desktop
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/run-pi-dark.svg" />
  <source media="(prefers-color-scheme: light)" srcset="./assets/run-pi-light.svg" />
  <img alt="02 Raspberry Pi: one-shot bootstrap script." src="./assets/run-pi-light.svg" width="840" />
</picture>

```bash
curl -fsSL https://raw.githubusercontent.com/mtaibo/dotfiles/main/install-rpi.sh | bash
```

Personal configuration tailored to my machines (fork and adapt usernames and hardware). Full overview at **[migueltaibo.com/dotfiles](https://www.migueltaibo.com/dotfiles)**.

---

<sub>Part of <a href="https://www.migueltaibo.com">migueltaibo.com</a> &nbsp;·&nbsp; <a href="https://github.com/mtaibo">GitHub</a> &nbsp;·&nbsp; <a href="https://github.com/mtaibo/tpcloud">TPCloud</a></sub>
