# pull: git pull every GitHub repo in ~/workspace plus the dotfiles.
#
# Fast-forwards when it can and rebases local commits onto the remote when the
# branch has diverged (like `git pull --rebase`, but never stashing). Anything
# it can't do cleanly (a conflict, local changes in the way, a merge or rebase
# already in progress) is undone, left as it was and listed at the end with
# the command to fix it, and the exit code is 1.

set -uo pipefail
export GIT_TERMINAL_PROMPT=0

if [ -t 1 ]; then
  bold=$'\e[1m' dim=$'\e[2m' green=$'\e[32m' yellow=$'\e[33m' red=$'\e[31m' reset=$'\e[0m'
else
  bold='' dim='' green='' yellow='' red='' reset=''
fi

# The Mac uses ~/Dotfiles and ~/Workspace, Linux ~/dotfiles and ~/workspace.
# One of each (macOS is case-insensitive, so both names are the same folder).
candidates=()
for d in "$HOME/dotfiles" "$HOME/Dotfiles"; do
  [ -d "$d/.git" ] && { candidates+=("$d"); break; }
done
for w in "$HOME/workspace" "$HOME/Workspace"; do
  [ -d "$w" ] || continue
  for d in "$w"/*/; do
    d=${d%/}
    [ -e "$d/.git" ] && candidates+=("$d")
  done
  break
done

repos=()
for d in "${candidates[@]}"; do
  case "$(git -C "$d" config --get remote.origin.url)" in
    *github.com*) repos+=("$d") ;;
  esac
done

if [ ${#repos[@]} -eq 0 ]; then
  echo "pull: no GitHub repos found in ~/workspace or the dotfiles"
  exit 0
fi

# Fetch them all at once, then go through them one by one.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for i in "${!repos[@]}"; do
  (git -C "${repos[$i]}" fetch --quiet --prune origin >"$tmp/$i" 2>&1 || echo "$?" >"$tmp/$i.failed") &
done
wait

problems=()
width=0
for d in "${repos[@]}"; do
  n=$(basename "$d")
  [ ${#n} -gt "$width" ] && width=${#n}
done

line() { printf "%s %-${width}s  %s\n" "$1" "$2" "$3"; }
ok() { line "${green}✓${reset}" "$1" "$2"; }
skip() { line "${dim}–${reset}" "$1" "${dim}$2${reset}"; }
fail() {
  line "${red}✗${reset}" "$1" "${red}$2${reset}"
  problems+=("${bold}$1${reset} (${3})"$'\n'"    $2"$'\n'"    ${dim}fix: $4${reset}")
}

for i in "${!repos[@]}"; do
  d=${repos[$i]}
  name=$(basename "$d")
  path=${d/#$HOME/\~}
  g() { git -C "$d" "$@"; }

  if [ -e "$tmp/$i.failed" ]; then
    fail "$name" "couldn't fetch: $(tail -n 1 "$tmp/$i")" "$path" "cd $path && git fetch"
    continue
  fi

  gitdir=$(g rev-parse --absolute-git-dir)
  if [ -d "$gitdir/rebase-merge" ] || [ -d "$gitdir/rebase-apply" ] || [ -e "$gitdir/MERGE_HEAD" ]; then
    fail "$name" "a merge or rebase is already in progress" "$path" \
      "cd $path && git status (finish it, or git rebase --abort / git merge --abort)"
    continue
  fi

  if ! branch=$(g symbolic-ref --short -q HEAD); then
    skip "$name" "detached HEAD, skipped"
    continue
  fi
  if ! upstream=$(g rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null); then
    skip "$name" "$branch has no upstream, skipped"
    continue
  fi

  read -r ahead behind < <(g rev-list --left-right --count "HEAD...@{u}")
  unpushed=""
  [ "$ahead" -gt 0 ] && unpushed=" ${yellow}($ahead to push)${reset}"

  if [ "$behind" -eq 0 ]; then
    ok "$name" "${dim}up to date${reset}$unpushed"
    continue
  fi

  if [ "$ahead" -eq 0 ]; then
    if out=$(g merge --ff-only --quiet '@{u}' 2>&1); then
      ok "$name" "pulled $behind commit$([ "$behind" -eq 1 ] || echo s)"
    else
      files=$(grep $'^\t' <<<"$out" | sed 's/^[[:space:]]*//' | paste -sd ' ' -)
      fail "$name" "local changes would be overwritten: ${files:-$(tail -n 1 <<<"$out")}" "$path" \
        "cd $path, commit those changes, then pull again"
    fi
    continue
  fi

  # Diverged: put the local commits on top of the remote ones.
  if [ -n "$(g status --porcelain --untracked-files=no)" ]; then
    fail "$name" "$branch and $upstream have diverged ($ahead local, $behind remote) and there are uncommitted changes" "$path" \
      "cd $path, commit the changes, then git pull --rebase"
    continue
  fi
  if g rebase --quiet '@{u}' >/dev/null 2>&1; then
    ok "$name" "rebased $ahead local commit$([ "$ahead" -eq 1 ] || echo s) onto $behind new ${yellow}($ahead to push)${reset}"
  else
    files=$(g diff --name-only --diff-filter=U | paste -sd ' ' -)
    g rebase --abort >/dev/null 2>&1
    fail "$name" "conflict rebasing $ahead local commit$([ "$ahead" -eq 1 ] || echo s) onto $behind new: ${files:-see git status}" "$path" \
      "cd $path && git pull --rebase, resolve, git rebase --continue"
  fi
done

if [ ${#problems[@]} -eq 0 ]; then
  echo
  echo "${green}pull: all ${#repos[@]} repos done${reset}"
  exit 0
fi

echo
echo "${red}${bold}pull: ${#problems[@]} of ${#repos[@]} repos need your attention${reset} ${dim}(left as they were)${reset}"
for p in "${problems[@]}"; do
  echo "  $p"
done
echo
echo "${dim}Fix them by hand, or ask your AI: \"pull left a conflict in <repo>, fix it\".${reset}"
exit 1
