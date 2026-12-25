# Antigravity CLI (agy) settings, close to Claude Code's auto mode: it runs
# almost everything on its own and only stops for what is hard to undo or
# leaves the machine (pushes, deploys, sudo, deleting).
#
# agy writes ~/.gemini/antigravity-cli/settings.json itself (/config, the
# "always allow" answers, trusted workspaces), so it can't be a read-only
# symlink into the Nix store. Each switch merges these settings into the file
# instead: the keys below win, and the allow/ask/deny lists are joined with
# what agy saved there, so nothing it learned between switches is lost.
#
# Rules are "action(target)" and Deny > Ask > Allow, so command(*) in allow
# still prompts for anything in ask. Commands match word by word as a prefix.
{ config, pkgs, lib, ... }:
let
  home = config.home.homeDirectory;

  settings = {
    agentMode = "auto";
    allowNonWorkspaceAccess = true;
    permissions = {
      allow = [
        "command(*)"
        "read_file(*)"
        "write_file(*)"
        "read_url(*)"
        "execute_url(*)"
        "mcp(*)"
      ];

      ask = map (c: "command(${c})") [
        # Leaves the machine or rewrites shared history.
        "git push"
        "git reset --hard"
        "git clean"
        "git checkout ."
        "git restore"
        "git branch -D"
        "git stash"
        "git rebase"
        "git filter-branch"
        "gh pr create"
        "gh pr merge"
        "gh pr close"
        "gh issue create"
        "gh issue close"
        "gh release"
        "gh repo create"
        "gh repo delete"
        "gh repo edit"
        "gh api"
        "npm publish"
        "cargo publish"
        "wrangler deploy"
        "docker push"

        # Deleting, privileges and the system itself.
        "rm -rf"
        "rm -r"
        "sudo"
        "doas"
        "chmod -R"
        "chown -R"
        "dd"
        "mkfs"
        "diskutil erase"
        "diskutil partitionDisk"
        "shutdown"
        "reboot"
        "launchctl"
        "systemctl"
        "darwin-rebuild switch"
        "nixos-rebuild switch"
        "home-manager switch"
        "nix-collect-garbage"
        "docker system prune"
        "docker volume rm"
        "kill -9"
        "killall"
        "pkill"
      ];

      # Keys and credentials: never read or written by the agent.
      deny = lib.concatMap (p: [
        "read_file(${home}/${p})"
        "write_file(${home}/${p})"
      ]) [
        ".ssh"
        ".gnupg"
        ".aws"
        ".config/gh"
        ".netrc"
      ];
    };
  };

  managed = pkgs.writeText "antigravity-cli-settings.json" (builtins.toJSON settings);
in {
  home.activation.antigravitySettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    settingsFile="$HOME/.gemini/antigravity-cli/settings.json"
    run mkdir -p "$(dirname "$settingsFile")"
    if [ -s "$settingsFile" ]; then
      existing="$settingsFile"
    else
      existing=${pkgs.writeText "empty.json" "{}"}
    fi
    merged="$(${pkgs.jq}/bin/jq -s '
      .[0] as $old | .[1] as $new
      | ($old * $new)
      | .permissions = reduce ("allow", "ask", "deny") as $k ($new.permissions;
          .[$k] = ((($old.permissions[$k]) // []) + $new.permissions[$k] | unique))
    ' "$existing" ${managed})"
    if [ -z "''${DRY_RUN:-}" ]; then
      printf '%s\n' "$merged" > "$settingsFile"
      chmod 600 "$settingsFile"
    fi
  '';
}
