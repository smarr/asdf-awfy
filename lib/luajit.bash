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
	awk '{print "luajit-" $1}' <<<"$luajit_releases"
}

resolve_luajit_commit() {
	local version="$1"
	local commit

	if [[ "$version" =~ ^[0-9a-f]{40}$ ]]; then
		printf '%s\n' "$version"
		return
	fi
	commit=$(awk -v version="$version" '$1 == version { print $2 }' <<<"$luajit_releases") || return
	if [[ -z "$commit" ]]; then
		echo "No LuaJIT release found for $version." >&2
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
