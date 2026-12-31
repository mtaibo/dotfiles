# `keys`: the password manager in the terminal, a menu to find, copy, create and
# edit what is in Bitwarden. It keeps nothing and does no cryptography: that is
# the job of Bitwarden's own program, bw, which holds the vault open in the
# background for a while. The account is asked for the first time: this repo is
# public. Only on Miguel's account.
{ pkgs, pkgsUnstable, ... }: {
  home.packages = [
    (import ../lib { inherit pkgs; } "keys" {
      vars.bw = "${pkgsUnstable.bitwarden-cli}/bin/bw";
    })
  ];
}
