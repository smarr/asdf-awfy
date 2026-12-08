#!/usr/bin/env bash

set -euo pipefail

TOOL_NAME="awfy"

# shellcheck source=./lib/luajit.bash
source "$(dirname "${BASH_SOURCE[0]}")/luajit.bash"

fail() {
	echo -e "asdf-$TOOL_NAME: $*"
	exit 1
}

prefix_version_list() {
	local prefix="$1"
	local versions="$2"
	local version
	for version in $versions; do
		echo "$prefix$version"
	done
}

check_install_type_is_version() {
	if [[ "$ASDF_INSTALL_TYPE" != "version" ]]; then
		echo "The AWFY plugin only supports version-based installations"
		exit 1
	fi
}

curl_opts=(-fsSL)
curl_large_download_opts=(-fSL --progress-bar)

github_releases() {
	local project="$1"
	local -a opts=("${curl_opts[@]}")

	if [[ -n "${GITHUB_API_TOKEN:-}" ]]; then
		opts+=(-H "Authorization: Bearer $GITHUB_API_TOKEN")
	fi
	curl "${opts[@]}" "https://api.github.com/repos/$project/releases" || {
		echo "Could not fetch GitHub releases for $project." >&2
		return 1
	}
}

sort_versions() {
	sed 'h; s/[+-]/./g; s/.p\([[:digit:]]\)/.z\1/; s/$/.z/; G; s/\n/ /' |
		LC_ALL=C sort -t. -k 1,1 -k 2,2n -k 3,3n -k 4,4n -k 5,5n | awk '{print $2}'
}

list_all_versions() {
	list_all_graalpyjvm_versions
	list_all_graaljs_versions "all"
	list_all_pharo_versions
	list_all_squeak_versions
	list_all_pypysrc_versions
	list_all_oracle_graalvm_ea_versions
	list_all_luajit_versions
}

list_all_pharo_versions() {
	local cmd="curl -s"
	local versions_html versions
	versions_html=$(eval "$cmd" 'https://files.pharo.org/get-files/')
	versions=$(echo "$versions_html" | grep -o '<a href="[^"]*"' | grep -o -E '[0-9]+' | sort -n)
	prefix_version_list 'pharo-' "$versions"
}

get_arch_bits() {
	if [[ "$(uname -m)" == *"64"* ]]; then
		echo "64"
	else
		echo "32"
	fi
}

list_all_squeak_versions() {
	local arch_bits
	arch_bits=$(get_arch_bits)
	local cmd="curl -s"
	local versions_html versions release_urls releases
	versions_html=$(eval "$cmd" 'https://files.squeak.org/')
	versions=$(echo "$versions_html" |
		grep -o '<a href="[^"]*"' |
		grep -o -E '[0-9]+\.[0-9]+/' |
		grep -o -E '[0-9]+\.[0-9]+')

	release_urls=""
	for version in $versions; do
		release_urls="$release_urls https://files.squeak.org/$version/"
	done

	releases=$(eval "$cmd" "$release_urls" |
		grep -o '>Squeak[^/]*/' |
		grep -o 'Squeak[^<]*' |
		grep "${arch_bits}bit")

	for release in $releases; do
		local v r
		v=$(echo "$release" | grep -o -E '[0-9]+\.[0-9]+')
		r=$(echo "$release" | grep -o -E '[0-9][0-9][0-9]+')
		echo "squeak-$v-$r"
	done
}

list_all_pypysrc_versions() {
	local cmd="curl -s --compressed"
	local versions_html versions
	versions_html=$(eval "$cmd" 'https://downloads.python.org/pypy/')

	local prefix=">pypy-"         # the - is not included, but fixes off-by-one error
	local suffix="--src.tar.bz2<" # added extra - to fix off-by-one error

	versions=$(echo "$versions_html" |
		grep -o -E '>pypy[0-9]+\.[0-9]+[^<]+-src\.tar\.bz2<' |
		cut -c${#prefix}- |
		rev | cut -c${#suffix}- | rev)
	prefix_version_list 'pypysrc-' "$versions"
}

list_all_graalpyjvm_versions() {
	local versions os_filter arch_filter
	os_filter=$(get_jq_filter_for_os)
	arch_filter=$(get_jq_filter_for_arch "amd64")

	versions=$(github_releases oracle/graalpython |
		jq -r ".[] | select(.prerelease == false and (.tag_name | startswith(\"graal-\"))) |
			select(any(.assets[]; $os_filter | $arch_filter |
				.name | contains(\"-jvm-\") and endswith(\".tar.gz\") and (contains(\"-community\") | not))) |
			.tag_name | ltrimstr(\"graal-\")") || return
	prefix_version_list 'graalpy-jvm-' "$versions"
}

list_all_graaljs_versions() {
	if [ $# -eq 0 ]; then
		local type="all"
	else
		local type="$1"
	fi

	local release_json versions
	release_json=$(github_releases oracle/graaljs) || return

	if [[ "$type" != "jvm" ]]; then
		versions=$(echo "$release_json" |
			jq -r '.[] | select (.prerelease == false) | select (.tag_name | contains("graal-")) | select (any(.assets[]; .name | contains("jvm") | not)) | .tag_name | ltrimstr("graal-")')
		prefix_version_list 'graaljs-' "$versions"
	fi
	if [[ "$type" != "native" ]]; then

		versions=$(echo "$release_json" |
			jq -r '.[] | select (.prerelease == false) | select (.tag_name | contains("graal-")) | select (any(.assets[]; .name | contains("jvm"))) | .tag_name | ltrimstr("graal-")')
		prefix_version_list 'graaljs-jvm-' "$versions"
	fi
}

list_all_oracle_graalvm_ea_versions() {
	local release_json versions
	release_json=$(github_releases graalvm/oracle-graalvm-ea-builds) || return
	versions=$(echo "$release_json" |
		jq -r '.[] | select(any(.assets[]; .name | contains(".sha256") | not)) | select(any(.assets[]; .name | contains(".tar.gz"))) | .tag_name')
	prefix_version_list 'oracle-graalvm-ea-' "$versions"
}

get_jq_filter_for_os() {
	local kernel_name
	kernel_name=$(uname -s | tr '[:upper:]' '[:lower:]')
	if [[ "$kernel_name" == "darwin" ]]; then
		kernel_name="macos"
	fi
	echo "select(.name | contains(\"$kernel_name\"))"
}

get_jq_filter_for_arch() {
	local arch
	arch=$(uname -m)
	if [[ "$arch" == "x86_64" ]]; then
		arch="$1"
	elif [[ "$arch" == "arm64" ]]; then
		arch="aarch64"
	fi
	echo "select(.name | contains(\"$arch\"))"
}

get_jq_filter_for_vm_type() {
	local type="$1"
	if [[ "$type" == "jvm" ]]; then
		echo "select(.name | contains(\"-jvm-\"))"
	elif [[ "$type" == "no-type" ]]; then
		echo "."
	else
		echo "select(.name | contains(\"-jvm-\") | not)"
	fi
}

release_url_graaljs() {
	local version="$1"
	local type="$2"
	local filter_for_graalnodejs='select(.name | contains("graalnodejs"))'
	local url
	url=$(release_url_graal_projects "graal-$version" "oracle/graaljs" "$type" "$filter_for_graalnodejs") || return

	# graalnodejs builds may not be available, fall back to standalone graaljs
	if [[ -z "$url" ]]; then
		local filter_for_graaljs='select(.name | startswith("graaljs-"))'
		url=$(release_url_graal_projects "graal-$version" "oracle/graaljs" "$type" "$filter_for_graaljs") || return
	fi
	echo "$url"
}

release_url_graalpy() {
	local version="$1"
	local type="$2"
	release_url_graal_projects "graal-$version" "oracle/graalpython" "$type"
}

release_url_oracle_graalvm_ea() {
	local version="$1"
	release_url_graal_projects "$version" "graalvm/oracle-graalvm-ea-builds" "no-type"
}

download_pharo() {
	local version="$1"
	echo "Downloading Pharo $version"

	mkdir -p "$ASDF_DOWNLOAD_PATH"

	(cd "$ASDF_DOWNLOAD_PATH" && curl "${curl_opts[@]}" "https://get.pharo.org/$version" | bash)
	(cd "$ASDF_DOWNLOAD_PATH" && curl "${curl_opts[@]}" "https://get.pharo.org/vm$version" | bash)
	exit 0
}

get_squeak_os_name() {
	local os_name
	os_name=$(uname -s)
	if [[ "$os_name" == "Darwin" ]]; then
		os_name="macOS"
	fi
	echo "$os_name"
}

get_squeak_arch() {
	local arch
	arch=$(uname -m)
	if [[ "$arch" == "x86_64" ]]; then
		arch="x64"
	elif [[ "$arch" == "arm64" || "$arch" == "aarch64" ]]; then
		arch="ARMv8"
	fi
	echo "$arch"
}

release_url_squeak() {
	local version="$1"

	local cmd="curl -s"
	local arch_bits release_folder_url release_file v r os_name arch
	v=$(echo "$version" | cut -d- -f1)
	r=$(echo "$version" | cut -d- -f2)
	arch_bits=$(get_arch_bits)
	os_name=$(get_squeak_os_name)
	arch=$(get_squeak_arch)

	release_folder_url="https://files.squeak.org/$v/Squeak$version-${arch_bits}bit/"
	release_file=$(eval "$cmd" "$release_folder_url" |
		grep -o -E "Squeak$version-${arch_bits}bit-[0-9]+-$os_name-$arch\.[^\"<]+\"" |
		head -n 1 || true)
	if [[ -z "$release_file" ]]; then
		return
	fi
	release_file=${release_file%\"}
	echo "https://files.squeak.org/$v/Squeak$version-${arch_bits}bit/$release_file"
}

release_url_graal_projects() {
	local version="$1"
	local project="$2"
	local type="$3"

	if [[ "$#" -eq 3 ]]; then
		local additional_filter="."
	else
		local additional_filter="$4"
	fi

	local filter_for_version='select(.tag_name == "'$version'")'
	local filter_for_os filter_for_os filter_for_type
	filter_for_os=$(get_jq_filter_for_os)

	if [[ "$project" == "graalvm/oracle-graalvm-ea-builds" ]]; then
		filter_for_arch=$(get_jq_filter_for_arch "x64")
	else
		filter_for_arch=$(get_jq_filter_for_arch "amd64")
	fi
	filter_for_type=$(get_jq_filter_for_vm_type "$type")

	local filter_for_targz='select(.name | contains(".tar.gz"))'
	local discard_sha256='select(.name | contains(".sha256") | not)'
	local discard_community_edition='select(.name | contains("-community") | not)'

	local release_json
	release_json=$(github_releases "$project") || return

	echo "$release_json" |
		jq -r ".[] | $filter_for_version | .assets[] |
			$additional_filter |
			$filter_for_os |
			$filter_for_arch |
			$filter_for_targz |
			$filter_for_type |
			$discard_sha256 |
			$discard_community_edition | .browser_download_url"
}

download_release() {
	local url="$1"
	local filename="$2"
	local version="$3"

	echo "* Downloading $version..."
	curl "${curl_large_download_opts[@]}" -o "$filename" -C - "$url" || fail "Could not download $url"
}

install_version() {
	local install_type="$1"
	local version="$2"
	local install_path="$3"

	if [ "$install_type" != "version" ]; then
		fail "The AWFY plugin supports version-based installations only."
	fi

	if [[ "$version" == luajit-* ]]; then
		install_luajit "$ASDF_DOWNLOAD_PATH" "$install_path" || fail "An error occurred while installing $version."
		echo "$version installation was successful!"
	elif [[ "$version" == "pharo"* ]]; then
		mv "$ASDF_DOWNLOAD_PATH" "$install_path/../"
	else
		local download_targz=${ASDF_DOWNLOAD_PATH}.tar.gz
		local download_tarbz2=${ASDF_DOWNLOAD_PATH}.tar.bz2
		local download_dmg=${ASDF_DOWNLOAD_PATH}.dmg
		(
			mkdir -p "$install_path"
			if [[ -f "$download_targz" ]]; then
				tar -xzf "$download_targz" -C "$install_path" --strip-components=1
			elif [[ -f "$download_tarbz2" ]]; then
				tar -xjf "$download_tarbz2" -C "$install_path" --strip-components=1
			elif [[ -f "$download_dmg" ]]; then
				local mount_point
				mount_point=$(hdiutil attach "$download_dmg" | grep Volumes | cut -f3)

				if [[ "$version" == "squeak"* ]]; then
					# Squeak is distributed as a .app bundle
					cp -R "$mount_point"/*.app "$install_path/Squeak.app"
				else
					cp -R "$mount_point"/* "$install_path"
				fi

				hdiutil detach "$mount_point"
			else
				fail "Could not find downloaded file for $version"
			fi
			echo "$version installation was successful!"
		) || (
			rm -rf "$install_path"
			fail "An error occurred while installing $version."
		)
	fi
}
