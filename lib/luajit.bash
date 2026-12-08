#!/usr/bin/env bash

luajit_upstream=https://github.com/LuaJIT/LuaJIT

# The original release commits survive the removal of the upstream tags.
luajit_releases='2.0.1 92699e9ea9371173eb0d9f5fefa703878059009c
2.0.2 21af151af28d4b3524684b106bd19b02484f67f1
2.0.3 880ca300e8fb7b432b9d25ed377db2102e4cb63d
2.0.4 69e5342eb893815b18a1ec84ba74b0e0d1cc9beb
2.0.5 0bf80b07b0672ce874feedcc777afe1b791ccb5a
2.1.0-beta1 fb77f7dee7fff698736b48392a6057c60d0d7c2b
2.1.0-beta2 3e4a196777450f7db11067e93a17655ba3ee0d53
2.1.0-beta3 8271c643c21d1b2f344e339f559f2de6f3663191'

list_all_luajit_versions() {
	local count="${ASDF_AWFY_LUAJIT_SNAPSHOT_COUNT:-10}"
	local history

	awk '{print "luajit-" $1}' <<<"$luajit_releases"
	if [[ ! "$count" =~ ^[1-9][0-9]*$ ]]; then
		echo "ASDF_AWFY_LUAJIT_SNAPSHOT_COUNT must be a positive integer." >&2
		return 0
	fi
	if ! history=$(luajit_merge_history); then
		echo "Could not list LuaJIT snapshots. Showing historical releases." >&2
		return 0
	fi

	# Show one snapshot per date and return the latest version last.
	awk -v limit="$count" '
		NF && !seen[$1]++ {
			dates[++n] = $1
			if (n == limit) exit
		}
		END { while (n) print "luajit-2.1.0-" dates[n--] }
	' <<<"$history"
}

luajit_cache_file() {
	printf '%s\n' "${XDG_CACHE_HOME:-$HOME/.cache}/asdf-awfy/luajit-v2.1-merges"
}

luajit_merge_history() {
	local cache_file cached_tip="" cached_history="" remote_ref
	cache_file=$(luajit_cache_file)
	if [[ -r "$cache_file" ]]; then
		{ IFS= read -r cached_tip && cached_history=$(cat); } <"$cache_file" || cached_tip=""
	fi

	if remote_ref=$(GIT_TERMINAL_PROMPT=0 git ls-remote --exit-code "$luajit_upstream.git" refs/heads/v2.1); then
		if [[ "${remote_ref%%$'\t'*}" == "$cached_tip" ]]; then
			printf '%s\n' "$cached_history"
			return
		fi
		refresh_luajit_merge_history "$cache_file" && return
	fi
	if [[ -z "$cached_history" ]]; then
		return 1
	fi
	echo "Could not refresh LuaJIT merge history. Using cached snapshots." >&2
	printf '%s\n' "$cached_history"
}

refresh_luajit_merge_history() (
	local cache_file="$1"
	local workspace tip history staged

	workspace=$(mktemp -d "${TMPDIR:-/tmp}/asdf-awfy-luajit.XXXXXX") || return
	trap 'rm -rf -- "$workspace"' EXIT
	GIT_TERMINAL_PROMPT=0 git clone --bare --quiet --filter=tree:0 --single-branch --branch v2.1 \
		"$luajit_upstream.git" "$workspace/repo" || return
	tip=$(git -C "$workspace/repo" rev-parse refs/heads/v2.1) || return
	history=$(TZ=UTC git -C "$workspace/repo" log "$tip" --first-parent --merges \
		--date=format-local:%Y-%m-%d --format='%cd %H') || return

	if mkdir -p "${cache_file%/*}" && staged=$(mktemp "$cache_file.XXXXXX"); then
		if ! printf '%s\n' "$tip" "$history" >"$staged" || ! mv -f "$staged" "$cache_file"; then
			rm -f -- "$staged"
		fi
	fi
	printf '%s\n' "$history"
)

find_luajit_merge() {
	# History is newest first, so the last match is the day's first merge.
	awk -v date="$1" '$1 == date { commit = $2 } END { if (commit) print commit }'
}

resolve_luajit_commit() {
	local version="$1"
	local snapshot_pattern='^2\.1\.0-([0-9]{4}-[0-9]{2}-[0-9]{2})(-([0-9a-f]{40}))?$'
	local date cache_file history commit=""

	if [[ "$version" =~ ^[0-9a-f]{40}$ ]]; then
		printf '%s\n' "$version"
		return
	fi
	if [[ "$version" =~ $snapshot_pattern ]]; then
		date=${BASH_REMATCH[1]}
		commit=${BASH_REMATCH[3]}
		if [[ -z "$commit" ]]; then
			cache_file=$(luajit_cache_file)
			if [[ -r "$cache_file" ]]; then
				commit=$(find_luajit_merge "$date" <"$cache_file") || return
			fi
			if [[ -z "$commit" ]]; then
				history=$(luajit_merge_history) || return
				commit=$(find_luajit_merge "$date" <<<"$history") || return
			fi
		fi
	else
		commit=$(awk -v version="$version" '$1 == version { print $2 }' <<<"$luajit_releases") || return
	fi
	if [[ -z "$commit" ]]; then
		echo "No LuaJIT release or v2.1 merge found for $version." >&2
		return 1
	fi
	printf '%s\n' "$commit"
}

download_luajit() (
	local version="$1" download_path="$2"
	local commit archive
	commit=$(resolve_luajit_commit "$version") || return
	archive=$(mktemp "$download_path/luajit.XXXXXX") || return
	trap 'rm -f -- "$archive"' EXIT

	download_release "$luajit_upstream/archive/$commit.tar.gz" "$archive" "luajit-$version" &&
		mv -f "$archive" "$download_path/luajit.tar.gz"
)

install_luajit() (
	local download_path="$1" install_path="$2"
	local workspace executable

	# Rolling LuaJIT builds require an explicit deployment target on macOS.
	if [[ "$(uname -s)" == Darwin && -z "${MACOSX_DEPLOYMENT_TARGET:-}" ]]; then
		MACOSX_DEPLOYMENT_TARGET=$(sw_vers -productVersion | cut -d. -f1,2) || return
		export MACOSX_DEPLOYMENT_TARGET
	fi

	workspace=$(mktemp -d "${TMPDIR:-/tmp}/asdf-awfy-luajit.XXXXXX") || return
	trap 'rm -rf -- "$workspace"' EXIT

	tar -xzf "$download_path/luajit.tar.gz" -C "$workspace" --strip-components=1 || return
	make -C "$workspace" PREFIX="$install_path" || return
	make -C "$workspace" install PREFIX="$install_path" || return

	# LuaJIT betas only install a versioned executable.
	if [[ ! -x "$install_path/bin/luajit" ]]; then
		for executable in "$install_path"/bin/luajit-*; do
			if [[ -x "$executable" ]]; then
				ln -sf "${executable##*/}" "$install_path/bin/luajit" || return
				break
			fi
		done
	fi
	[[ -x "$install_path/bin/luajit" ]]
)
