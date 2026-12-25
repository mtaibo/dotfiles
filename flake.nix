{
  description = "dotfiles";
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-25.11";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin = {
      url = "github:LnL7/nix-darwin/nix-darwin-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    eacnix = {
      url = "github:samos667/eacnix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sf-mono-liga = {
      url = "github:shaunsingh/SFMono-Nerd-Font-Ligaturized";
      flake = false;
    };
    claude-desktop = {
      url = "github:poeck/claude-desktop-nix-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    stylix = {
      url = "github:nix-community/stylix/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.firefox-gnome-theme.follows = "firefox-gnome-theme";
    };
    # Tagged per Firefox release; bump the tag with Firefox (nixpkgs-unstable,
    # see modules/home/browsers/firefox.nix).
    firefox-gnome-theme = {
      url = "github:rafaelmardojai/firefox-gnome-theme/v157.1";
      flake = false;
    };
  };

  outputs = inputs@{ self, nixpkgs, home-manager, nix-darwin, ... }:
  let
    dotfilesMeta = {
      version = nixpkgs.lib.trim (builtins.readFile ./VERSION);
      rev = self.shortRev or self.dirtyShortRev or "dev";
    };

    mkUnstable = system: import inputs.nixpkgs-unstable {
      inherit system;
      config.allowUnfree = true;
    };

    # The NixOS machines: the same system, each with its own host file.
    workstation = host:
      let
        pkgsUnstable = mkUnstable "x86_64-linux";
      in nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs pkgsUnstable dotfilesMeta; };
        modules = [
          host
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.extraSpecialArgs = { inherit inputs pkgsUnstable dotfilesMeta; };
            home-manager.backupFileExtension = "backup";
          }
        ];
      };
  in {
    homeConfigurations.tphome = home-manager.lib.homeManagerConfiguration {
      pkgs = nixpkgs.legacyPackages.aarch64-linux;
      extraSpecialArgs = {
        inherit inputs dotfilesMeta;
        pkgsUnstable = mkUnstable "aarch64-linux";
      };
      modules = [ ./hosts/tphome/home.nix ];
    };

    nixosConfigurations.desktop = workstation ./hosts/desktop/default.nix;
    nixosConfigurations.laptop = workstation ./hosts/laptop/default.nix;
    nixosConfigurations.installer = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit inputs; };
      modules = [ ./hosts/installer/default.nix ];
    };

    packages.x86_64-linux.installer =
      self.nixosConfigurations.installer.config.system.build.isoImage;

    darwinConfigurations.macbook =
      let
        pkgsUnstable = mkUnstable "aarch64-darwin";
      in nix-darwin.lib.darwinSystem {
        system = "aarch64-darwin";
        specialArgs = { inherit inputs pkgsUnstable dotfilesMeta; };
        modules = [
          ./hosts/macbook/default.nix
          home-manager.darwinModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.users.migueltaibo = import ./hosts/macbook/home.nix;
            home-manager.extraSpecialArgs = { inherit inputs pkgsUnstable dotfilesMeta; };
            home-manager.backupFileExtension = "backup";
          }
        ];
      };
  };
}
