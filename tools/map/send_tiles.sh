#!/bin/bash
# Hands LiDAR tiles from your own computer to the repository, for a build machine that
# cannot be given big files any other way.
#
#   bash send_tiles.sh [FILE...]   send the files named; with none named, the TQ28SE and
#                                  TQ38SW tiles found on your Desktop or in Downloads
#   bash send_tiles.sh --receive   fetch what was sent into map_data/raw/ and check it
#                                  (run inside a checkout of the repository)
#   bash send_tiles.sh --done      delete the branch again once the tiles have arrived
#
#   --ssh          push with an SSH key instead of over HTTPS
#   --remote URL   some other copy of the repository
#   --yes          do not ask before sending
#
# The files go to a branch of their own, "lidar-upload". It shares no history with the
# game, is never merged, and is replaced on every run. Each file is cut into pieces small
# enough for GitHub, with a list of checksums so the other end can tell that every byte
# arrived. Only the files named are read or sent. The repository is public, so send
# nothing here that is not open data; the Environment Agency tiles are (Open Government
# Licence v3.0).
#
# It runs on the bash that macOS ships (3.2), on Linux and in Git Bash on Windows.
set -eo pipefail

HTTPS_URL="https://github.com/fadil-karim/LondonVice.git"
SSH_URL="git@github.com:fadil-karim/LondonVice.git"
BRANCH="lidar-upload"
# 45 MiB. GitHub warns about files over 50 MB and refuses them over 100 MB.
PIECE=47185920

mode="send"
remote=""
ask="yes"
files=()

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }

while [ $# -gt 0 ]; do
	case "$1" in
		--receive) mode="receive" ;;
		--done) mode="done" ;;
		--ssh) remote="$SSH_URL" ;;
		--remote)
			if [ $# -lt 2 ]; then echo "--remote needs a URL" >&2; exit 2; fi
			remote="$2"; shift ;;
		--yes) ask="no" ;;
		-h|--help) usage; exit 0 ;;
		-*) echo "Unknown option: $1" >&2; exit 2 ;;
		*) files+=("$1") ;;
	esac
	shift
done

sha256() {
	if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$@"; else sha256sum "$@"; fi
}

megabytes() { awk -v b="$1" 'BEGIN { printf "%7.1f MB", b / 1048576 }'; }

sign_in_help() {
	cat >&2 <<'EOF'

The push did not go through. If it stopped while sending, run this again. If git could
not sign in to GitHub, one of these puts that right:

  * GitHub's own command-line tool:   gh auth login     then     gh auth setup-git
  * a personal access token (github.com, Settings, Developer settings), given as the
    password when git asks; the account password itself is not accepted
  * an SSH key that GitHub knows:     add --ssh to the command
EOF
}

work=""
cleanup() { if [ -n "$work" ] && [ -d "$work" ]; then rm -rf "$work"; fi; }
trap cleanup EXIT

# ---------------------------------------------------------------------------------------
if [ "$mode" = "done" ]; then
	[ -n "$remote" ] || remote="$HTTPS_URL"
	# git only pushes from inside a repository, so an empty one is made for the purpose.
	work="$(mktemp -d "${TMPDIR:-/tmp}/londonvice-tiles.XXXXXX")"
	git init -q "$work"
	seen=0
	git -C "$work" ls-remote --exit-code "$remote" "refs/heads/$BRANCH" >/dev/null 2>&1 || seen=$?
	if [ "$seen" -eq 2 ]; then
		echo "There is no branch $BRANCH at $remote: nothing to delete."
		exit 0
	fi
	if git -C "$work" -c push.negotiate=false push "$remote" --delete "$BRANCH"; then
		echo "The branch $BRANCH is gone."
	else
		sign_in_help
		exit 1
	fi
	exit 0
fi

# ---------------------------------------------------------------------------------------
if [ "$mode" = "receive" ]; then
	root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
	if [ -z "$root" ] || [ ! -d "$root/map_data/raw" ]; then
		echo "Run this inside a checkout of the repository: map_data/raw/ was not found." >&2
		exit 1
	fi
	if [ -z "$remote" ]; then
		remote="$(git -C "$root" remote get-url origin 2>/dev/null || true)"
		[ -n "$remote" ] || remote="$HTTPS_URL"
	fi
	work="$(mktemp -d "${TMPDIR:-/tmp}/londonvice-tiles.XXXXXX")"
	# The pieces are fetched into a repository of their own, so the checkout never holds them.
	git init -q --bare "$work/git"
	if ! git -C "$work/git" fetch -q --depth 1 "$remote" "refs/heads/$BRANCH"; then
		echo "Nothing to fetch: there is no branch $BRANCH at $remote." >&2
		exit 1
	fi
	mkdir "$work/files"
	git -C "$work/git" archive FETCH_HEAD | tar -x -C "$work/files"
	if [ ! -s "$work/files/SHA256SUMS" ]; then
		echo "The branch holds no list of checksums, so nothing was taken from it." >&2
		exit 1
	fi
	count=0
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		want="${line%% *}"
		name="${line#*  }"
		case "$name" in
			""|.*|*/*) echo "Refusing an odd file name in the list: $name" >&2; exit 1 ;;
		esac
		if git -C "$root" ls-files --error-unmatch "map_data/raw/$name" >/dev/null 2>&1; then
			echo "Refusing to write over a file the repository keeps: map_data/raw/$name" >&2
			exit 1
		fi
		if ! cat "$work/files/$name.part-"* > "$root/map_data/raw/$name.arriving" 2>/dev/null; then
			rm -f "$root/map_data/raw/$name.arriving"
			echo "The pieces of $name are not on the branch. Send it again." >&2
			exit 1
		fi
		got="$(sha256 "$root/map_data/raw/$name.arriving")"
		got="${got%% *}"
		if [ "$got" != "$want" ]; then
			rm -f "$root/map_data/raw/$name.arriving"
			echo "$name did not arrive whole (checksum differs). Send it again." >&2
			exit 1
		fi
		mv -f "$root/map_data/raw/$name.arriving" "$root/map_data/raw/$name"
		size=$(( $(wc -c < "$root/map_data/raw/$name") ))
		echo "$(megabytes "$size")  map_data/raw/$name  (checksum matches)"
		count=$((count + 1))
	done < "$work/files/SHA256SUMS"
	echo "$count file(s) received. Now run tools/map/build_map.sh."
	exit 0
fi

# ---------------------------------------------------------------------------------------
# Sending.
[ -n "$remote" ] || remote="$HTTPS_URL"

if [ "${#files[@]}" -eq 0 ]; then
	# The zips as downloaded; failing that, tiles a browser has already unpacked into a folder.
	# The tile's name may be in the file's own name or in its folder's.
	while IFS= read -r found; do
		files+=("$found")
	done < <(find "$HOME/Desktop" "$HOME/Downloads" -maxdepth 2 -type f \
		\( -ipath '*tq28se*' -o -ipath '*tq38sw*' \) -iname '*.zip' 2>/dev/null | sort)
	if [ "${#files[@]}" -eq 0 ]; then
		while IFS= read -r found; do
			files+=("$found")
		done < <(find "$HOME/Desktop" "$HOME/Downloads" -maxdepth 2 -type f \
			\( -ipath '*tq28se*' -o -ipath '*tq38sw*' \) \
			\( -iname '*.tif' -o -iname '*.tiff' -o -iname '*.asc' \) 2>/dev/null | sort)
	fi
	if [ "${#files[@]}" -eq 0 ]; then
		cat >&2 <<EOF
No TQ28SE or TQ38SW tiles were found on the Desktop or in Downloads.
Name the files yourself (type the command, then drag them into this window):

  bash send_tiles.sh FILE...

On a Mac, the Terminal may also have been refused access to those folders: allow it
under System Settings, Privacy & Security, Files and Folders.
EOF
		exit 1
	fi
fi

start="$PWD"
total=0
paths=()
sums=()
i=0
while [ "$i" -lt "${#files[@]}" ]; do
	path="${files[$i]}"
	i=$((i + 1))
	case "$path" in /*) ;; *) path="$start/$path" ;; esac
	if [ ! -f "$path" ] || [ ! -r "$path" ] || [ ! -s "$path" ]; then
		echo "Not a file with something in it that can be read: $path" >&2
		exit 1
	fi
	name="$(basename "$path")"
	case "$name" in
		.*) echo "A file name may not start with a dot: $name" >&2; exit 1 ;;
	esac
	case "$name" in
		*.[Zz][Ii][Pp])
			# A zip keeps its list of contents at the very end, so one cut short has none.
			if command -v unzip >/dev/null 2>&1 && ! unzip -l "$path" >/dev/null 2>&1; then
				echo "Not a whole zip file: $path" >&2
				echo "Its download may have been cut short. Fetch it again, or move it out of the way." >&2
				exit 1
			fi ;;
	esac
	sum="$(sha256 "$path")"
	sum="${sum%% *}"
	# A file found twice (a copy on the Desktop and another in Downloads, say) is sent once.
	same=""
	j=0
	while [ "$j" -lt "${#paths[@]}" ]; do
		if [ "${sums[$j]}" = "$sum" ]; then same="${paths[$j]}"; fi
		j=$((j + 1))
	done
	if [ -n "$same" ]; then
		echo "Leaving out $path: the same file as $same."
		continue
	fi
	j=0
	while [ "$j" -lt "${#paths[@]}" ]; do
		if [ "$(basename "${paths[$j]}")" = "$name" ]; then
			echo "Two different files are both called $name. Rename one, or name the one to send." >&2
			exit 1
		fi
		j=$((j + 1))
	done
	paths+=("$path")
	sums+=("$sum")
	total=$(( total + $(wc -c < "$path") ))
done

echo "To $remote, branch $BRANCH (the repository is public):"
for path in "${paths[@]}"; do
	echo "  $(megabytes $(( $(wc -c < "$path") )))  $path"
done
echo "  $(megabytes "$total")  in all"
if [ "$ask" = "yes" ]; then
	answer=""
	read -r -p "Send them? [y/N] " answer < /dev/tty || true
	case "$answer" in
		y|Y|yes|Yes|YES) ;;
		*) echo "Nothing was sent."; exit 0 ;;
	esac
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/londonvice-tiles.XXXXXX")"
cd "$work"
git init -q .
git symbolic-ref HEAD "refs/heads/$BRANCH"
# The tiles are compressed already: squeezing them again only costs time.
git config core.compression 0
printf '* -text -delta\n' > .gitattributes
: > SHA256SUMS
listing=""
k=0
while [ "$k" -lt "${#paths[@]}" ]; do
	path="${paths[$k]}"
	name="$(basename "$path")"
	echo "Cutting up $name"
	split -b "$PIECE" "$path" "./$name.part-"
	printf '%s  %s\n' "${sums[$k]}" "$name" >> SHA256SUMS
	listing="$listing
- $name"
	k=$((k + 1))
done
git add -A .
TZ=UTC git -c user.name="Fid" -c user.email="fid_kk@proton.me" -c commit.gpgsign=false \
	commit -q --no-verify -m "Hand over LiDAR tiles for the map build" \
	-m "Cut into pieces small enough to push, with their checksums in
SHA256SUMS. This branch shares no history with the game and is deleted
once the tiles have been received.
$listing"

echo "Sending. This takes as long as uploading $(megabytes "$total" | sed 's/^ *//')."
if ! git push --force --no-verify --progress "$remote" "HEAD:refs/heads/$BRANCH"; then
	sign_in_help
	exit 1
fi

cat <<EOF

Sent. Say that the tiles are on the branch $BRANCH.
Once they have been received, run this again with --done to delete the branch.
EOF
