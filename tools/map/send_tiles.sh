#!/bin/bash
# Hands LiDAR tiles from your own computer to the repository, for a build machine that
# cannot be given big files any other way. Run it with --help for how.
#
# It has to run on the bash that macOS ships (3.2) with the BSD tools beside it, on Linux
# and in Git Bash on Windows, so it keeps to what all of them share: no associative
# arrays, no ${var,,}, no options that only the GNU tools have.
set -eo pipefail
# Plain messages and plain sorting, whatever language the computer is set to.
export LC_ALL=C

HTTPS_URL="https://github.com/fadil-karim/LondonVice.git"
SSH_URL="git@github.com:fadil-karim/LondonVice.git"
BRANCH="lidar-upload"
# 45 MiB. GitHub warns about files over 50 MB and refuses them over 100 MB.
PIECE=47185920
# More than this in one go (1.5 GiB) is a mistake, a point cloud say, not a few tiles.
MOST=1610612736
# The squares the map lies in, as the download page names them, and the 1 km squares
# inside those two, which is how older tiles are named.
OURS='tq28se|tq38sw|tq2[5-9]8[0-4]|tq3[0-4]8[0-4]'
# How any 5 km square is written: two letters, two digits and a quarter.
SQUARE='[a-z][a-z][0-9][0-9](ne|nw|se|sw)'
WHERE="Soho is in the square TQ28SE, and the last 20 m of the map to the east are in TQ38SW."

usage() {
	cat <<'EOF'
Hands LiDAR tiles from your own computer to the repository, for a build machine that
cannot be given big files any other way.

  bash send_tiles.sh [FILE...]   send the files or folders named; with none named, the
                                 Soho tiles found on your Desktop or in Downloads
  bash send_tiles.sh --receive   fetch what was sent into map_data/raw/ and check it
                                 (run inside a checkout of the repository)
  bash send_tiles.sh --done      delete the branch again once the tiles have arrived

  --ssh          push with an SSH key instead of over HTTPS
  --remote URL   some other copy of the repository
  --yes          do not ask before sending
  --any-square   send a tile even though its name says it is for another square

Soho is in the 5 km square TQ28SE, and the last 20 m of the map to the east are in
TQ38SW. A tile named for any other square is left where it is, with a line saying so.

The files go to a branch of their own, "lidar-upload". It shares no history with the
game and is never merged. Each file is cut into pieces small enough for GitHub and the
pieces are pushed one at a time, so a push that fails costs one piece: run the script
again the same day and it carries on from the piece that did not arrive. A list of
checksums goes last, so the other end can tell that every byte arrived. Only the files
shown before you say yes are read or sent. The repository is public, so send nothing
here that is not open data; the Environment Agency tiles are (Open Government Licence
v3.0).
EOF
}

mode="send"
remote=""
ask="yes"
any_square="no"
files=()

while [ $# -gt 0 ]; do
	case "$1" in
		--receive) mode="receive" ;;
		--done) mode="done" ;;
		--ssh) remote="$SSH_URL" ;;
		--remote)
			if [ $# -lt 2 ]; then echo "--remote needs a URL" >&2; exit 2; fi
			remote="$2"; shift ;;
		--yes) ask="no" ;;
		--any-square) any_square="yes" ;;
		-h|--help) usage; exit 0 ;;
		-*) echo "Unknown option: $1" >&2; exit 2 ;;
		*) files+=("$1") ;;
	esac
	shift
done

sha256() {   # of what comes in on standard input
	if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi
}

megabytes() { awk -v b="$1" 'BEGIN { printf "%7.1f MB", b / 1048576 }'; }

size_of() { echo $(( $(wc -c 2>/dev/null < "$1") + 0 )); }

shown() {   # a path as a person would write it
	case "$1" in
		"$HOME"/*) printf '~%s' "${1#"$HOME"}" ;;
		*) printf '%s' "$1" ;;
	esac
}

kind_of() {
	case "$1" in
		*.[Zz][Ii][Pp]) echo "zip" ;;
		*.[Tt][Ii][Ff]|*.[Tt][Ii][Ff][Ff]|*.[Aa][Ss][Cc]) echo "raster" ;;
		*) echo "other" ;;
	esac
}

squares_in() {   # the 5 km squares a name speaks of, in capitals, on one line
	printf '%s\n' "$1" | { grep -oiE "(^|[^a-z0-9])$SQUARE([^a-z0-9]|\$)" || true; } \
		| tr -cd 'A-Za-z0-9\n' | tr 'a-z' 'A-Z' | sort -u | tr '\n' ' ' | sed 's/ *$//'
}

tile_files() {   # every zip, tif and asc below a folder, so many folders deep; hidden ones left out
	find "$1" -maxdepth "$2" \( -name '.*' -prune \) -o \( -type f \
		\( -iname '*.zip' -o -iname '*.tif' -o -iname '*.tiff' -o -iname '*.asc' \) -print \) \
		2>/dev/null || true
}

cannot_read() {   # what the system says when a folder cannot be looked into; nothing when it can
	if [ -d "$1" ]; then
		{ ls "$1" 2>&1 >/dev/null || true; } | head -n 1
	fi
}

shut_out() {   # $1 the folder, $2 what the system said
	cat >&2 <<EOF

The system would not let this window look in $(shown "$1"):
  $2
EOF
	if [ "$(uname -s 2>/dev/null || true)" = "Darwin" ]; then
		cat >&2 <<'EOF'
On a Mac that is a privacy setting. Open System Settings, Privacy & Security, Files and
Folders, find the app you are typing this into (Terminal, iTerm ...) and switch on the
Desktop and Downloads folders for it. Then run the same line again. If it still says no,
quit that app, open it again and try once more.
EOF
	fi
}

sign_in_help() {
	cat >&2 <<'EOF'

GitHub did not accept the sign-in. One of these puts that right:

  * GitHub's own command-line tool: run   gh auth login   and then this again
  * a personal access token (github.com, Settings, Developer settings, Personal access
    tokens; it has to be allowed to write this repository's contents), given as the
    password when git asks. The account's own password is not accepted.
  * an SSH key that GitHub knows: add --ssh to the command
EOF
}

work=""
sign_in_kept=""
cleanup() {
	if [ -n "$sign_in_kept" ]; then
		git credential-cache --socket="$sign_in_kept" exit >/dev/null 2>&1 || true
	fi
	if [ -n "$work" ] && [ -d "$work" ]; then
		cd / 2>/dev/null || true
		rm -rf "$work"
	fi
}
trap cleanup EXIT

if ! git --version >/dev/null 2>&1; then
	echo "git is not ready to use on this computer." >&2
	if [ "$(uname -s 2>/dev/null || true)" = "Darwin" ]; then
		echo "Run   xcode-select --install   let it finish, then run this again." >&2
	fi
	exit 1
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/londonvice-tiles.XXXXXX")"

# ---------------------------------------------------------------------------------------
if [ "$mode" = "done" ]; then
	[ -n "$remote" ] || remote="$HTTPS_URL"
	# git only pushes from inside a repository, so an empty one is made for the purpose.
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
	# The pieces are fetched into a repository of their own, so the checkout never holds them.
	git init -q --bare "$work/git"
	if ! git -C "$work/git" fetch -q --depth 1 "$remote" "refs/heads/$BRANCH"; then
		echo "Nothing to fetch: there is no branch $BRANCH at $remote." >&2
		exit 1
	fi
	mkdir "$work/files"
	git -C "$work/git" archive FETCH_HEAD | tar -x -C "$work/files"
	if [ ! -s "$work/files/SHA256SUMS" ]; then
		echo "The hand-over is not finished: the list of checksums, which goes last, is not on" >&2
		echo "the branch yet. Nothing was taken from it." >&2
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
		got="$(sha256 < "$root/map_data/raw/$name.arriving")"
		got="${got%% *}"
		if [ "$got" != "$want" ]; then
			rm -f "$root/map_data/raw/$name.arriving"
			echo "$name did not arrive whole (checksum differs). Send it again." >&2
			exit 1
		fi
		mv -f "$root/map_data/raw/$name.arriving" "$root/map_data/raw/$name"
		echo "$(megabytes "$(size_of "$root/map_data/raw/$name")")  map_data/raw/$name  (checksum matches)"
		count=$((count + 1))
	done < "$work/files/SHA256SUMS"
	echo "$count file(s) received. Now run tools/map/build_map.sh."
	exit 0
fi

# ---------------------------------------------------------------------------------------
# Sending. First: which files.
[ -n "$remote" ] || remote="$HTTPS_URL"

chosen=()
if [ "${#files[@]}" -gt 0 ]; then
	i=0
	while [ "$i" -lt "${#files[@]}" ]; do
		given="${files[$i]%/}"
		i=$((i + 1))
		case "$given" in /*) ;; *) given="$PWD/$given" ;; esac
		if [ -d "$given" ]; then
			said="$(cannot_read "$given")"
			if [ -n "$said" ]; then shut_out "$given" "$said"; exit 1; fi
			n=0
			while IFS= read -r found; do
				chosen+=("$found")
				n=$((n + 1))
			done < <(tile_files "$given" 4 | sort)
			if [ "$n" -eq 0 ]; then
				echo "No zip, tif or asc file was found in the folder $given" >&2
				exit 1
			fi
		else
			chosen+=("$given")
		fi
	done
else
	echo "Looking for the Soho tiles on the Desktop and in Downloads."
	: > "$work/seen"
	looked=0
	shut=0
	for place in "$HOME/Desktop" "$HOME/Downloads" "$HOME/OneDrive/Desktop"; do
		if [ ! -d "$place" ]; then continue; fi
		said="$(cannot_read "$place")"
		if [ -n "$said" ]; then shut_out "$place" "$said"; shut=$((shut + 1)); continue; fi
		looked=$((looked + 1))
		tile_files "$place" 5 | sort >> "$work/seen"
	done

	# Named for one of the map's own squares: zips first, then tiles a browser has
	# already unpacked, unless the zip they came out of is going anyway.
	inside=""
	while IFS= read -r found; do
		if [ "$(kind_of "$found")" = "zip" ]; then
			chosen+=("$found")
			inside="$inside
$(unzip -l "$found" 2>/dev/null || true)"
		fi
	done < <(grep -iE "$OURS" "$work/seen" || true)
	while IFS= read -r found; do
		if [ "$(kind_of "$found")" != "zip" ]; then
			if printf '%s\n' "$inside" | grep -F -- "$(basename "$found")" >/dev/null; then continue; fi
			chosen+=("$found")
		fi
	done < <(grep -iE "$OURS" "$work/seen" || true)

	# LiDAR tiles named for some other square: they stay where they are, and get a line.
	grep -viE "$OURS" "$work/seen" | grep -iE '(^|[^a-z])(lidar|dsm|dtm)([^a-z]|$)' \
		| grep -iE "(^|[^a-z0-9])$SQUARE([^a-z0-9]|\$)" > "$work/elsewhere" || true

	if [ "${#chosen[@]}" -gt 0 ] && [ -s "$work/elsewhere" ]; then
		n="$(grep -c . "$work/elsewhere")"
		if [ "$n" -eq 1 ]; then
			echo "Leaving 1 tile for another square where it is."
		else
			echo "Leaving $n tiles for other squares where they are."
		fi
	fi

	if [ "${#chosen[@]}" -eq 0 ]; then
		# Say what is there instead, so a tile for the wrong square does not look like a fault.
		others=0
		while IFS= read -r found; do
			if [ "$others" -eq 0 ]; then
				echo >&2
				echo "There are LiDAR tiles here, but none of them is for Soho:" >&2
				echo >&2
			fi
			others=$((others + 1))
			if [ "$others" -le 16 ]; then
				printf '  %-8s%s\n' "$(squares_in "$(basename "$(dirname "$found")")/$(basename "$found")")" "$(shown "$found")" >&2
			fi
		done < "$work/elsewhere"
		if [ "$others" -gt 16 ]; then echo "  ... and $((others - 16)) more" >&2; fi
		echo >&2
		if [ "$others" -gt 0 ]; then
			echo "$WHERE" >&2
			echo "Those are the ones to download. Nothing was sent." >&2
		elif [ "$shut" -gt 0 ]; then
			echo "Nothing was sent: the tiles may well be in a folder this window was kept out of." >&2
		elif [ "$looked" -eq 0 ]; then
			echo "There is no Desktop or Downloads folder in $HOME to look in. Name the files instead." >&2
		else
			cat >&2 <<EOF
No tile for Soho was found on the Desktop or in Downloads (zip, tif or asc files with
TQ28SE or TQ38SW in their name, up to five folders deep). $WHERE
If the tiles are somewhere else or have other names, type the line again, add a space,
drag them from the Finder into this window and press Return.
EOF
		fi
		exit 1
	fi
fi

# Second: look at each file before anything is cut or sent.
taken() {   # is a file already going under this name?
	local j=0
	while [ "$j" -lt "${#names[@]}" ]; do
		if [ "${names[$j]}" = "$1" ]; then return 0; fi
		j=$((j + 1))
	done
	return 1
}

paths=()
sums=()
names=()
sizes=()
total=0
pieces=0
left_out=0
plain=1    # stays 1 while every file is a zip, which git need not try to squeeze
i=0
while [ "$i" -lt "${#chosen[@]}" ]; do
	path="${chosen[$i]}"
	i=$((i + 1))
	if [ ! -f "$path" ] || [ ! -s "$path" ] || ! head -c 1 "$path" >/dev/null 2>&1; then
		said="$(cannot_read "$(dirname "$path")")"
		if [ -n "$said" ]; then shut_out "$(dirname "$path")" "$said"; exit 1; fi
		echo "Not a file with something in it that can be read: $path" >&2
		exit 1
	fi
	name="$(basename "$path")"
	case "$name" in
		.*) echo "A file name may not start with a dot: $name" >&2; exit 1 ;;
	esac
	if [ "$any_square" = "no" ]; then
		label="$(basename "$(dirname "$path")")/$name"
		if ! printf '%s\n' "$label" | grep -iE "$OURS" >/dev/null; then
			square="$(squares_in "$name")"
			if [ -n "$square" ]; then
				echo "Leaving out $(shown "$path"): it is for the square $square, which Soho is not in."
				left_out=$((left_out + 1))
				continue
			fi
		fi
	fi
	if [ "$(kind_of "$name")" = "zip" ]; then
		# A zip keeps its list of contents at the very end, so one cut short has none.
		if command -v unzip >/dev/null 2>&1 && ! unzip -l "$path" >/dev/null 2>&1; then
			echo "Not a whole zip file: $path" >&2
			echo "Its download may have been cut short. Fetch it again, or move it out of the way." >&2
			exit 1
		fi
	else
		plain=0
	fi
	sum="$(sha256 < "$path")"
	sum="${sum%% *}"
	# A file found twice (a copy on the Desktop and another in Downloads, say) is sent once.
	same=""
	j=0
	while [ "$j" -lt "${#paths[@]}" ]; do
		if [ "${sums[$j]}" = "$sum" ]; then same="${paths[$j]}"; fi
		j=$((j + 1))
	done
	if [ -n "$same" ]; then
		echo "Leaving out $(shown "$path"): the same file as $(shown "$same")."
		continue
	fi
	# Two different files with one name: the second travels with its folder's name in front.
	if taken "$name"; then
		name="$(basename "$(dirname "$path")")-$name"
		case "$name" in
			.*) echo "A file name may not start with a dot: $name" >&2; exit 1 ;;
		esac
		if taken "$name"; then
			echo "Two different files would both travel as $name. Rename one of them." >&2
			exit 1
		fi
	fi
	size="$(size_of "$path")"
	paths+=("$path")
	sums+=("$sum")
	names+=("$name")
	sizes+=("$size")
	total=$((total + size))
	pieces=$((pieces + (size + PIECE - 1) / PIECE))
done

if [ "${#paths[@]}" -eq 0 ]; then
	echo >&2
	if [ "$left_out" -gt 0 ]; then
		echo "$WHERE" >&2
		echo "Those are the ones to download. Nothing was sent." >&2
		echo "(To send a tile for another square all the same, add --any-square.)" >&2
	else
		echo "Nothing to send." >&2
	fi
	exit 1
fi
if [ "$total" -gt "$MOST" ]; then
	echo "That is $(megabytes "$total" | sed 's/^ *//') in all, more than one run should carry. Name fewer files." >&2
	exit 1
fi

echo
echo "These go to $remote, branch $BRANCH, where anyone can read them:"
echo
i=0
while [ "$i" -lt "${#paths[@]}" ]; do
	line="  $(megabytes "${sizes[$i]}")  $(shown "${paths[$i]}")"
	if [ "${names[$i]}" != "$(basename "${paths[$i]}")" ]; then line="$line  (as ${names[$i]})"; fi
	echo "$line"
	i=$((i + 1))
done
if [ "$pieces" -eq 1 ]; then how="in one piece"; else how="in $pieces pieces of 45 MB or less"; fi
echo "  $(megabytes "$total")  in all, sent $how"
echo
if [ "$ask" = "yes" ]; then
	answer=""
	read -r -p "Send them? [y/N] " answer < /dev/tty || true
	case "$answer" in
		y|Y|yes|Yes|YES) ;;
		*) echo "Nothing was sent."; exit 0 ;;
	esac
fi

# Third: a repository of its own, one commit for each piece.
repo="$work/repo"
mkdir "$repo"
cd "$repo"
git init -q .
git symbolic-ref HEAD "refs/heads/$BRANCH"
# Nothing of this computer's own git habits (hooks, signing, line endings) belongs here.
git config core.hooksPath /dev/null
git config commit.gpgsign false
git config core.autocrlf false
git config i18n.commitEncoding UTF-8
git config gc.auto 0
# Zips are squeezed already; squeezing them again only costs time.
if [ "$plain" -eq 1 ]; then git config core.compression 0; else git config core.compression 1; fi
# A whole piece goes in one request of known length, which is what a long push over a
# poor connection most often trips on otherwise.
git config http.postBuffer 67108864
git config http.version HTTP/1.1
case "$remote" in
	https://*|http://*)
		asked_gh="no"
		case "$remote" in
			https://github.com/*)
				if command -v gh >/dev/null 2>&1 && gh auth token >/dev/null 2>&1; then
					# GitHub's own tool is signed in on this computer: let git ask it.
					git config --add credential.helper '!gh auth git-credential'
					asked_gh="yes"
				fi ;;
		esac
		if [ "$asked_gh" = "no" ] && [ -z "$(git config --get-all credential.helper 2>/dev/null || true)" ]; then
			# Nothing here remembers a sign-in, and each piece is a push of its own: keep
			# it in memory until this run ends, so it is asked for once.
			sign_in_kept="$work/sign-in"
			git config credential.helper "cache --timeout=7200 --socket='$sign_in_kept'"
		fi ;;
esac

# The same files cut on the same day give the same commits, which is how a second run
# knows where the first one stopped.
now="$(date -u +%s)"
stamp="$((now - now % 86400)) +0000"
record() {   # one more commit on the branch: $1 its first line, $2 the rest
	GIT_AUTHOR_NAME="Fid" GIT_AUTHOR_EMAIL="fid_kk@proton.me" GIT_AUTHOR_DATE="$stamp" \
	GIT_COMMITTER_NAME="Fid" GIT_COMMITTER_EMAIL="fid_kk@proton.me" GIT_COMMITTER_DATE="$stamp" \
		git commit -q --no-verify -m "$1" -m "$2"
	commits+=("$(git rev-parse HEAD)")
}

printf '* -text -delta -filter\n' > .gitattributes
git add -f -- .gitattributes
: > "$work/SHA256SUMS"
commits=()
labels=()
listing=""
k=0
i=0
while [ "$i" -lt "${#paths[@]}" ]; do
	name="${names[$i]}"
	echo "Cutting up $name"
	split -b "$PIECE" "${paths[$i]}" "./$name.part-"
	printf '%s  %s\n' "${sums[$i]}" "$name" >> "$work/SHA256SUMS"
	listing="$listing
- $name"
	for piece in "./$name.part-"*; do
		k=$((k + 1))
		git add -f -- "$piece"
		record "Hand over piece $k of $pieces of the LiDAR tiles" "${piece#./}

One piece to a commit, so that each push stays small and a failed one
can be taken up again. The list of checksums comes last. This branch
shares no history with the game and is deleted once the tiles have been
received."
		labels+=("piece $k of $pieces ($(megabytes "$(size_of "$piece")" | sed 's/^ *//'))")
		# The commit has it now; the copy in the folder would only take up room.
		rm -f -- "$piece"
	done
	i=$((i + 1))
done
if [ "$k" -ne "$pieces" ]; then
	echo "The files changed while they were being cut up. Run this again." >&2
	exit 1
fi
cp "$work/SHA256SUMS" ./SHA256SUMS
git add -f -- SHA256SUMS
record "Add the checksums that complete the hand-over" "Every piece is on the branch once this commit is: put together, they
have to match SHA256SUMS.
$listing"
labels+=("the list of checksums")

# Fourth: push them in order, starting after whatever an earlier run got across.
push_one() {   # $1 the commit. 0 it arrived, 1 it would not go, 2 the sign-in was refused
	local try=1 refused=0 status
	while :; do
		git push --force --no-verify --progress "$remote" "$1:refs/heads/$BRANCH" 2>&1 | tee "$work/push.log"
		status="${PIPESTATUS[0]}"
		if [ "$status" -eq 0 ]; then return 0; fi
		if grep -iE 'authentication failed|permission denied|permission to .* denied|could not read (username|password)|invalid username|invalid credentials|repository not found|terminal prompts disabled|returned error: 40[13]' "$work/push.log" >/dev/null; then
			# A sign-in that had gone stale is forgotten by git on the way out, so one more
			# try can be enough.
			if [ "$refused" -ge 1 ]; then return 2; fi
			refused=1
		else
			if [ "$try" -ge 3 ]; then return 1; fi
			try=$((try + 1))
			echo "That did not go through. Trying again in a moment (try $try of 3)." >&2
			sleep $((try * 5))
		fi
	done
}

count="${#commits[@]}"
tip="$(GIT_TERMINAL_PROMPT=0 git ls-remote "$remote" "refs/heads/$BRANCH" 2>/dev/null | awk 'NR == 1 { print $1 }' || true)"
arrived=0
i=0
while [ "$i" -lt "$count" ]; do
	if [ "${commits[$i]}" = "$tip" ]; then arrived=$((i + 1)); fi
	i=$((i + 1))
done
if [ "$arrived" -eq "$count" ]; then
	echo
	echo "All of it had arrived already on an earlier run."
elif [ "$arrived" -gt 0 ]; then
	echo
	echo "An earlier run got $arrived of the $count pushes across. Carrying on from there."
fi
k="$arrived"
while [ "$k" -lt "$count" ]; do
	echo
	echo "Sending ${labels[$k]}"
	result=0
	push_one "${commits[$k]}" || result=$?
	if [ "$result" -ne 0 ]; then
		if [ "$result" -eq 2 ]; then
			sign_in_help
		else
			echo >&2
			echo "The push would not go through, three times running. That is most often the" >&2
			echo "connection, and a VPN can do it too." >&2
		fi
		echo >&2
		echo "$k of the $count pushes arrived and are kept. Run the same line again today and it" >&2
		echo "carries on from there." >&2
		exit 1
	fi
	k=$((k + 1))
done

cat <<EOF

Sent, all of it. Say that the tiles are on the branch $BRANCH.
Once they have been received, run this again with --done to delete the branch.
EOF
