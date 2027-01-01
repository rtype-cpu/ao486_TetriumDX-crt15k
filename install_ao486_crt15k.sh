#!/bin/bash
# Installs the ao486 crt15k core (ao486 TetriumDX with 15 kHz arcade CRT output)
# as the core that 0MHz DOS games launch. Run it from the MiSTer Scripts menu.
# Run it again to update or remove the core. From a shell:
#   install_ao486_crt15k.sh [install|uninstall]
#
# What it changes:
#   _Computer/ao486_tdx15k_<date>.rbf  added (older ao486_tdx15k_* builds removed)
#   games/ao486*/boot0.rom             an outdated official BIOS is updated, and the
#                                      old one kept as boot0.rom.before-crt15k
#   games/ao486/boot0.rom, boot1.rom   added if missing
# It does not touch the regular ao486 core, the games, the settings or MiSTer.ini.

export LC_ALL=C    # MiSTer compares core names byte by byte
shopt -s nullglob nocaseglob

BASE_URL="${CRT15K_URL:-https://raw.githubusercontent.com/rtype-cpu/ao486_TetriumDX-crt15k/main}"
MEDIA="${CRT15K_MEDIA:-/media}"
FAT="$MEDIA/fat"
COMPUTER="$FAT/_Computer"

# Official ao486 boot0.rom versions this core can hang with: older than 2026-11-20, and (the last one)
# the one of 2026-11-20, which gives up too soon when the card is slow to save
OLD_BIOS="
00bc68b6f0bfcee9fa3524f21d4f519afd2c8707c882c1636959ba6ba3cae997
024f76228fdc562ff00b1e354e90424c88c074f824e3a8fb38d808f3cc71b4c9
1de1f3c01ec71012c63f08dc87d0da7d4ebeb8a4fe9b3442cfeff65d5b001254
5b9eef1d4c03ad1a0401048618c2cfa6cecb40bf8956c1bcada7b22f0fe9dd29
db658e2845d11b8f0160edc71c0b310ca22ed6e42e6f36650bdc822dab112dcd
e70c8843ac9c6485856d360ad6a306934ccc8399fc4c777c930373da84c4331e
5745731581b3cb0bca5764cbc4a4b853ebe49e053a634bd43705732b9332781a
"

die() {
	echo
	echo "ERROR: $*"
	exit 1
}

hash_of() {
	local h
	h=$(sha256sum "$1" 2>/dev/null) && echo "${h%% *}"
}

wanted_hash() {
	awk -v f="$1" '$2 == f { print $1 }' "$TMP/SHA256SUMS"
}

# fetch <path in the repository>: downloads to $TMP
fetch() {
	local cert=() c
	# curl on the MiSTer finds no certificates by itself; the updater's list is newer
	for c in /etc/ssl/certs/cacert.pem "$FAT/Scripts/.config/downloader/cacert.pem"; do
		[ -s "$c" ] && cert=(--cacert "$c")
	done
	curl -fsSL "${cert[@]}" --connect-timeout 15 --retry 3 -o "$TMP/${1##*/}" "$BASE_URL/$1" ||
		die "Could not download $1. Check the network connection, and the MiSTer's date if the error mentions a certificate. Nothing was changed by this step."
}

fetch_checked() {
	fetch "$1"
	[ "$(hash_of "$TMP/${1##*/}")" = "$(wanted_hash "${1##*/}")" ] ||
		die "The download of $1 is damaged. Please run this script again."
}

# put <file> <destination>: copies to the card, checks the copy, then renames it into place
put() {
	if ! cp "$1" "$2.part" || ! sync || ! cmp -s "$1" "$2.part" || ! mv -f "$2.part" "$2"; then
		rm -f "$2.part"
		die "Could not write $2. Is the card full or read-only?"
	fi
}

# The core MiSTer picks for <rbf>_computer/ao486</rbf>: the last name in byte order
active_core() {
	local f last="" n
	for f in "$COMPUTER"/ao486[._]*rbf; do
		n="${f##*/}"
		case "$n" in *.[rR][bB][fF]) ;; *) continue ;; esac
		[[ "$n" > "$last" ]] && last="$n"
	done
	echo "$last"
}

# The ao486 folder in use, in MiSTer's own search order
games_dir() {
	local r d
	for r in "$MEDIA"/usb0 "$MEDIA"/usb1 "$MEDIA"/usb2 "$MEDIA"/usb3 "$MEDIA"/usb4 "$MEDIA"/usb5 \
		"$MEDIA"/network "$FAT/cifs" "$FAT"; do
		for d in "$r/$1" "$r/games/$1"; do
			[ -d "$d" ] && echo "$d" && return
		done
	done
	echo "$FAT/games/$1"
}

update_bios() {
	local main dir d have new
	main=$(games_dir ao486)
	new=$(wanted_hash boot0.rom)

	mkdir -p "$main" || die "Could not create $main."
	if [ ! -f "$main/boot0.rom" ]; then
		fetch_checked releases/boot0.rom
		put "$TMP/boot0.rom" "$main/boot0.rom"
		echo "Added the BIOS (boot0.rom)."
	fi
	if [ ! -f "$main/boot1.rom" ]; then
		fetch_checked releases/boot1.rom
		put "$TMP/boot1.rom" "$main/boot1.rom"
		echo "Added the video BIOS (boot1.rom)."
	fi

	# Some 0MHz games use their own folder (ao486-<name>) with their own BIOS
	for dir in "$main" "${main%/*}"/ao486-*/; do
		d="${dir%/}"
		[ -f "$d/boot0.rom" ] || continue
		have=$(hash_of "$d/boot0.rom")
		[ "$have" = "$new" ] && continue
		if [[ "$OLD_BIOS" == *"$have"* && -n "$have" ]]; then
			[ -f "$TMP/boot0.rom" ] || fetch_checked releases/boot0.rom
			[ -f "$d/boot0.rom.before-crt15k" ] || put "$d/boot0.rom" "$d/boot0.rom.before-crt15k"
			put "$TMP/boot0.rom" "$d/boot0.rom"
			echo "Updated the BIOS in ${d##*/}."
		else
			echo "NOTE: ${d##*/} has a custom BIOS. It was left alone."
			echo "If games hang, use boot0.rom from the core's page."
		fi
	done
}

# ini_value <key>: the value MiSTer uses for ao486 (the last one in [MiSTer] or [ao486])
ini_value() {
	[ -f "$FAT/MiSTer.ini" ] || return
	awk -v key="$1" '
		{ sub(/\r$/, ""); sub(/;.*/, ""); line = tolower($0); gsub(/[ \t]/, "", line) }
		line ~ /^\[/ {
			s = line; sub(/^\[/, "", s); sub(/\].*/, "", s)
			on = (s == "mister" || s == "ao486")
			if (s ~ /\*/) { sub(/\*.*/, "", s); on = (index("ao486", s) == 1) }
			next
		}
		on && index(line, key "=") == 1 { v = substr(line, length(key) + 2) }
		END { print v }' "$FAT/MiSTer.ini"
}

check_ini() {
	local fix=()
	[ "$(ini_value vga_scaler)" = 1 ] && fix+=("vga_scaler=0")
	[ "$(ini_value direct_video)" = 1 ] && fix+=("direct_video=0")
	[ ${#fix[@]} -eq 0 ] && return
	echo
	echo "ACTION NEEDED for a 15 kHz picture:"
	echo "add this at the end of MiSTer.ini:"
	echo "  [ao486]"
	printf '  %s\n' "${fix[@]}"
}

do_install() {
	local name hash f active mgls

	echo "Checking for the latest build..."
	fetch releases/crt15k/SHA256SUMS
	name=$(awk '$2 ~ /^ao486_tdx15k_[0-9]+\.rbf$/ { print $2; exit }' "$TMP/SHA256SUMS")
	hash=$(wanted_hash "$name")
	[[ -n "$name" && ${#hash} -eq 64 ]] || die "The list of builds could not be read."

	# BIOS first: the new core must not become active with a BIOS it hangs on
	if [ "$(hash_of "$COMPUTER/$name")" = "$hash" ]; then
		echo "$name is already installed."
		update_bios
	else
		echo "Downloading $name..."
		fetch_checked "releases/crt15k/$name"
		update_bios
		put "$TMP/$name" "$COMPUTER/$name"
		echo "Installed $name."
	fi

	for f in "$COMPUTER"/ao486_tdx15k_*.rbf; do
		[ "${f##*/}" = "$name" ] && continue
		rm -f "$f" && echo "Removed the older ${f##*/}."
	done
	sync

	active=$(active_core)
	echo
	if [ "$active" = "$name" ]; then
		echo "Done. 0MHz DOS games now use it."
	else
		echo "WARNING: 0MHz DOS games will use"
		echo "  $active"
		echo "because its name sorts later. Move it out of"
		echo "_Computer to use this core."
	fi
	mgls=("$FAT/_DOS Games"/*.mgl "$FAT/_DOS Games"/*/*.mgl)
	[ ${#mgls[@]} -eq 0 ] && echo "NOTE: no 0MHz games found in _DOS Games."
	check_ini
	echo
	echo "The VGA port now outputs 15 kHz in ao486."
	echo "On a normal VGA monitor, remove this core."
}

do_uninstall() {
	local f active found=0
	for f in "$COMPUTER"/ao486_tdx15k_*.rbf; do
		rm -f "$f" || die "Could not remove $f."
		echo "Removed ${f##*/}."
		found=1
	done
	sync
	[ $found = 0 ] && echo "The crt15k core is not installed."
	active=$(active_core)
	if [ -n "$active" ]; then
		echo "0MHz DOS games now use $active."
	else
		echo "WARNING: there is no ao486 core left."
		echo "Run update or update_all to get it back."
	fi
}

[ -d "$COMPUTER" ] || die "$COMPUTER was not found. Run this script on the MiSTer."

TMP=$(mktemp -d /tmp/crt15k.XXXXXX) || die "Could not create a temporary folder."
trap 'rm -rf "$TMP"' EXIT

echo "ao486 crt15k: 15 kHz core for 0MHz DOS"
echo

action="$1"
if [ -z "$action" ]; then
	action=install
	installed=("$COMPUTER"/ao486_tdx15k_*.rbf)
	if [ ${#installed[@]} -gt 0 ] && [ -t 0 ] && [ -t 1 ] && command -v dialog >/dev/null; then
		action=$(dialog --stdout --title "ao486 crt15k" --menu "The core is installed." 10 50 2 \
			install "Check for an update" uninstall "Remove the core") || action=cancel
		clear
	fi
fi

case "$action" in
	install) do_install ;;
	uninstall) do_uninstall ;;
	cancel) echo "Nothing was changed." ;;
	*) die "Unknown option: $action (use install or uninstall)" ;;
esac
