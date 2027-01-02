# `keys`: the password manager in the terminal, a menu to find, copy, create and
# edit what is in 1Password. It keeps nothing and does no cryptography: that is
# the job of `op`, 1Password's own program, which the system installs
# (programs._1password) and its app lets in. Only on Miguel's account.
{ pkgs, ... }: {
  home.packages = [ (import ../lib { inherit pkgs; } "keys" { }) ];
  # tpcloud fills in its two-step code from here, if 1Password is open in that terminal.
  home.sessionVariables.TPCLOUD_CODE_COMMAND = "keys --code tpcloud";
}
