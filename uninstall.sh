#!/bin/sh

set -eu

OS_NAME=$(uname -s 2>/dev/null || echo unknown)

# Define color codes using tput for better compatibility
if command -v tput >/dev/null 2>&1 && [ -t 1 ] && [ -n "${TERM:-}" ]; then
	RC=$(tput sgr0 2>/dev/null || true)
	YELLOW=$(tput setaf 3 2>/dev/null || true)
	GREEN=$(tput setaf 2 2>/dev/null || true)
else
	RC=
	YELLOW=
	GREEN=
fi

resolve_user_home() {
	if [ -n "${SUDO_USER:-}" ] && command -v getent >/dev/null 2>&1; then
		resolved_home=$(getent passwd "$SUDO_USER" | cut -d: -f6 || true)
		if [ -n "$resolved_home" ]; then
			printf '%s\n' "$resolved_home"
			return 0
		fi
	fi
	printf '%s\n' "$HOME"
}

USER_HOME=$(resolve_user_home)
MYBASHDIR="$USER_HOME/.local/share/mybash"
BREW_BIN=""
PACKAGER=""
SUDO_CMD=""
KEEP_BREW_MANIFEST=0

print_colored() {
	color=$1
	message=$2
	printf '%s%s%s\n' "$color" "$message" "$RC"
}

command_exists() {
	command -v "$1" >/dev/null 2>&1
}

find_brew() {
	if command_exists brew; then
		command -v brew
	elif [ -x /opt/homebrew/bin/brew ]; then
		printf '%s\n' /opt/homebrew/bin/brew
	elif [ -x /usr/local/bin/brew ]; then
		printf '%s\n' /usr/local/bin/brew
	elif [ -x /home/linuxbrew/.linuxbrew/bin/brew ]; then
		printf '%s\n' /home/linuxbrew/.linuxbrew/bin/brew
	elif [ -x "$USER_HOME/.linuxbrew/bin/brew" ]; then
		printf '%s\n' "$USER_HOME/.linuxbrew/bin/brew"
	else
		return 1
	fi
}

os_release_value() {
	[ -r /etc/os-release ] || return 1
	(
		ID=
		ID_LIKE=
		VARIANT_ID=
		# shellcheck source=/dev/null
		. /etc/os-release
		case $1 in
		ID) printf '%s\n' "$ID" ;;
		ID_LIKE) printf '%s\n' "$ID_LIKE" ;;
		VARIANT_ID) printf '%s\n' "$VARIANT_ID" ;;
		esac
	)
}

is_mount_ro() {
	target_mount=$1
	[ -r /proc/mounts ] || return 1
	awk -v target="$target_mount" '
		$2 == target {
			found = 0
			split($4, opts, ",")
			for (i in opts) {
				if (opts[i] == "ro") {
					found = 1
				}
			}
		}
		END { exit(found ? 0 : 1) }
	' /proc/mounts
}

is_immutable_linux() {
	[ "$OS_NAME" = Linux ] || return 1

	os_id=$(os_release_value ID 2>/dev/null || true)
	os_variant=$(os_release_value VARIANT_ID 2>/dev/null || true)

	case $os_id in
	steamos | nixos | chimeraos | bazzite | bluefin | aurora | silverblue | kinoite | opensuse-microos | opensuse-aeon | opensuse-kalpa | vanilla)
		return 0
		;;
	esac

	case $os_variant in
	silverblue | kinoite | sway-atomic | budgie-atomic | cosmic-atomic | coreos | iot | steamdeck)
		return 0
		;;
	esac

	if [ -e /run/ostree-booted ] || [ -e /usr/bin/steamos-readonly ] || command_exists abroot; then
		return 0
	fi

	if is_mount_ro / || is_mount_ro /usr; then
		return 0
	fi

	return 1
}

determine_package_manager() {
	if [ "$OS_NAME" = Darwin ] || is_immutable_linux; then
		BREW_BIN=$(find_brew 2>/dev/null || true)
		if [ -n "$BREW_BIN" ]; then
			PACKAGER="brew"
			printf "Using brew (%s)\n" "$BREW_BIN"
			return 0
		fi
		if is_immutable_linux; then
			print_colored "$YELLOW" "Immutable Linux detected without Homebrew; skipping system package removal."
			PACKAGER=""
			return 0
		fi
	fi

	PACKAGEMANAGER='nala apt-get apt dnf yum pacman zypper emerge xbps-install'
	for pgm in ${PACKAGEMANAGER}; do
		if command_exists "$pgm"; then
			PACKAGER="$pgm"
			printf "Using %s\n" "$pgm"
			break
		fi
	done

	if [ -z "$PACKAGER" ]; then
		BREW_BIN=$(find_brew 2>/dev/null || true)
		if [ -n "$BREW_BIN" ]; then
			PACKAGER="brew"
			printf "Using brew (%s)\n" "$BREW_BIN"
			return 0
		fi
		if command_exists nix-env; then
			PACKAGER="nix-env"
			printf "Using nix-env\n"
			return 0
		fi
	fi

	if [ -z "$PACKAGER" ]; then
		print_colored "$YELLOW" "Can't find a supported package manager; skipping dependency removal."
	fi
}

determine_sudo_command() {
	if command_exists sudo; then
		SUDO_CMD="sudo"
	elif command_exists doas && [ -f "/etc/doas.conf" ]; then
		SUDO_CMD="doas"
	else
		SUDO_CMD="su -c"
	fi

	printf "Using %s as privilege escalation software\n" "$SUDO_CMD"
}

run_privileged() {
	if [ "$SUDO_CMD" = "su -c" ]; then
		su -c "$*"
	else
		"$SUDO_CMD" "$@"
	fi
}

uninstall_dependencies() {
	brew_manifest="$MYBASHDIR/installed-brew-formulae"
	if [ -z "$PACKAGER" ]; then
		if [ "$OS_NAME" != Darwin ] && [ -f "$brew_manifest" ]; then
			KEEP_BREW_MANIFEST=1
		fi
		return 0
	fi

	if [ "$PACKAGER" != "brew" ] && is_immutable_linux; then
		if [ -f "$brew_manifest" ]; then
			KEEP_BREW_MANIFEST=1
		fi
		print_colored "$YELLOW" "Immutable Linux detected; skipping system package removal."
		return 0
	fi

	set -- bash-completion tree multitail fastfetch neovim trash-cli

	print_colored "$YELLOW" "Uninstalling dependencies..."
	if [ "$PACKAGER" = "brew" ]; then
		if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
			if [ "$OS_NAME" != Darwin ] && [ -f "$brew_manifest" ]; then
				KEEP_BREW_MANIFEST=1
			fi
			print_colored "$YELLOW" "Skipping Homebrew package removal while running as root; rerun without sudo to uninstall Homebrew packages."
			return 0
		fi
		if [ "$OS_NAME" = Darwin ]; then
			brew_candidates="bash-completion bash-completion@2 tree multitail fastfetch neovim trash fzf zoxide starship"
			brew_installed=
			for formula in $brew_candidates; do
				if "$BREW_BIN" list --formula "$formula" >/dev/null 2>&1; then
					brew_installed="${brew_installed:+$brew_installed }$formula"
				fi
			done
			if [ -n "$brew_installed" ]; then
				# shellcheck disable=SC2086
				"$BREW_BIN" uninstall --ignore-dependencies $brew_installed || true
			fi
		else
			if [ ! -f "$brew_manifest" ]; then
				print_colored "$YELLOW" "No mybash Homebrew install record found; skipping Linuxbrew package removal to preserve pre-existing formulae."
				return 0
			fi
			current_brew_prefix=$("$BREW_BIN" --prefix 2>/dev/null || true)
			if [ -z "$current_brew_prefix" ]; then
				KEEP_BREW_MANIFEST=1
				print_colored "$YELLOW" "Could not determine Homebrew prefix; keeping install record for retry."
				return 0
			fi
			tab_char=$(printf '\t')
			remaining_manifest=$(mktemp)
			while IFS= read -r line || [ -n "$line" ]; do
				[ -n "$line" ] || continue
				case $line in
				*"$tab_char"*)
					rec_prefix=${line%%"$tab_char"*}
					rec_formula=${line#*"$tab_char"}
					;;
				*)
					printf '%s\n' "$line" >>"$remaining_manifest"
					print_colored "$YELLOW" "Skipping unprefixed Homebrew record '$line' to preserve unrelated installs."
					continue
					;;
				esac
				if [ -z "$rec_prefix" ] || [ -z "$rec_formula" ]; then
					continue
				fi
				if [ "$rec_prefix" != "$current_brew_prefix" ]; then
					printf '%s\n' "$line" >>"$remaining_manifest"
					continue
				fi
				if ! "$BREW_BIN" list --formula "$rec_formula" >/dev/null 2>&1; then
					continue
				fi
				if ! "$BREW_BIN" uninstall "$rec_formula"; then
					printf '%s\n' "$line" >>"$remaining_manifest"
					print_colored "$YELLOW" "Failed to uninstall Homebrew formula '$rec_formula'; keeping record for retry."
				fi
			done <"$brew_manifest"
			if [ -s "$remaining_manifest" ]; then
				mv -f "$remaining_manifest" "$brew_manifest"
				KEEP_BREW_MANIFEST=1
			else
				rm -f "$remaining_manifest" "$brew_manifest"
			fi
		fi
	elif [ "$PACKAGER" = "pacman" ]; then
		pacman_installed=
		for pkg in "$@"; do
			if pacman -Q "$pkg" >/dev/null 2>&1; then
				pacman_installed="${pacman_installed:+$pacman_installed }$pkg"
			fi
		done
		if [ -z "$pacman_installed" ]; then
			print_colored "$YELLOW" "No listed packages are installed via pacman; skipping pacman removal."
		elif command_exists yay; then
			# shellcheck disable=SC2086
			yay -Rns --noconfirm $pacman_installed || print_colored "$YELLOW" "yay removal failed; continuing with configuration cleanup."
		elif command_exists paru; then
			# shellcheck disable=SC2086
			paru -Rns --noconfirm $pacman_installed || print_colored "$YELLOW" "paru removal failed; continuing with configuration cleanup."
		else
			# shellcheck disable=SC2086
			run_privileged pacman -Rns --noconfirm $pacman_installed || print_colored "$YELLOW" "pacman removal failed; continuing with configuration cleanup."
		fi
	elif [ "$PACKAGER" = "nala" ] || [ "$PACKAGER" = "apt" ] || [ "$PACKAGER" = "apt-get" ]; then
		run_privileged "$PACKAGER" purge -y "$@"
	elif [ "$PACKAGER" = "emerge" ]; then
		run_privileged "$PACKAGER" --deselect app-shells/bash-completion app-text/tree app-text/multitail app-misc/fastfetch app-editors/neovim app-misc/trash-cli
	elif [ "$PACKAGER" = "xbps-install" ]; then
		run_privileged xbps-remove -Ry "$@"
	elif [ "$PACKAGER" = "nix-env" ]; then
		nix-env -e "$@" || print_colored "$YELLOW" "nix-env removal skipped or failed."
	elif [ "$PACKAGER" = "dnf" ] || [ "$PACKAGER" = "yum" ]; then
		run_privileged "$PACKAGER" remove -y "$@"
	else
		run_privileged "$PACKAGER" remove -y "$@"
	fi
}

uninstall_font() {
	for FONT_DIR in \
		"$USER_HOME/.local/share/fonts/JetBrainsMonoNerdFont" \
		"$USER_HOME/.local/share/fonts/MesloLGS Nerd Font Mono"; do
		if [ -d "$FONT_DIR" ]; then
			print_colored "$YELLOW" "Removing font directory: $FONT_DIR"
			rm -rf "$FONT_DIR"
		fi
	done
	if command_exists fc-cache; then
		fc-cache -f >/dev/null 2>&1 || true
	fi
}

uninstall_starship_and_fzf() {
	if [ -f "$USER_HOME/.local/bin/starship" ] || [ -L "$USER_HOME/.local/bin/starship" ]; then
		print_colored "$YELLOW" "Uninstalling Starship from $USER_HOME/.local/bin/starship..."
		rm -f "$USER_HOME/.local/bin/starship"
		print_colored "$GREEN" "Starship uninstalled"
	fi

	if [ -d "$USER_HOME/.fzf" ]; then
		if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
			print_colored "$YELLOW" "Skipping fzf uninstall script while running as root; rerun without sudo to remove ~/.fzf."
			return 0
		fi
		print_colored "$YELLOW" "Uninstalling fzf..."
		"$USER_HOME/.fzf/uninstall" || true
		rm -rf "$USER_HOME/.fzf"
		print_colored "$GREEN" "fzf uninstalled"
	fi
}

remove_configs() {
	print_colored "$YELLOW" "Removing configuration files..."

	# Remove the managed .bashrc symlink and restore the newest timestamped backup.
	if [ -L "$USER_HOME/.bashrc" ]; then
		rm "$USER_HOME/.bashrc"
		BASHRC_BACKUP=
		if [ -f "$USER_HOME/.bashrc.bak" ]; then
			BASHRC_BACKUP="$USER_HOME/.bashrc.bak"
		fi
		for BACKUP_CANDIDATE in "$USER_HOME"/.bashrc.bak.*; do
			if [ -f "$BACKUP_CANDIDATE" ]; then
				BASHRC_BACKUP=$BACKUP_CANDIDATE
			fi
		done
		if [ -n "$BASHRC_BACKUP" ]; then
			mv "$BASHRC_BACKUP" "$USER_HOME/.bashrc"
			print_colored "$GREEN" "Restored original .bashrc"
		fi
	fi

	# Remove starship config
	rm -f "$USER_HOME/.config/starship.toml"

	# Remove fastfetch config
	rm -f "$USER_HOME/.config/fastfetch/config.jsonc"
	rm -f "$USER_HOME/.local/bin/starship-theme"

	print_colored "$GREEN" "Configuration files removed"
}

restore_terminal_font() {
	if ! command_exists gsettings; then
		return 0
	fi

	FONT_BACKUP_DIR="$USER_HOME/.local/share/mybash"
	PTYXIS_BACKUP="$FONT_BACKUP_DIR/terminal-font-ptyxis.backup"
	GNOME_BACKUP="$FONT_BACKUP_DIR/terminal-font-gnome.backup"

	if [ -f "$PTYXIS_BACKUP" ]; then
		while IFS='=' read -r FONT_KEY FONT_VALUE; do
			case $FONT_KEY in
			use-system-font | font-name)
				gsettings set org.gnome.Ptyxis "$FONT_KEY" "$FONT_VALUE" 2>/dev/null || true
				;;
			esac
		done <"$PTYXIS_BACKUP"
		print_colored "$GREEN" "Restored the previous Ptyxis font settings"
	fi

	if [ -f "$GNOME_BACKUP" ]; then
		GNOME_PROFILE=
		while IFS='=' read -r FONT_KEY FONT_VALUE; do
			case $FONT_KEY in
			profile)
				GNOME_PROFILE=$FONT_VALUE
				;;
			use-system-font | font)
				if [ -n "$GNOME_PROFILE" ]; then
					GNOME_SCHEMA="org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:$GNOME_PROFILE/"
					gsettings set "$GNOME_SCHEMA" "$FONT_KEY" "$FONT_VALUE" 2>/dev/null || true
				fi
				;;
			esac
		done <"$GNOME_BACKUP"
		print_colored "$GREEN" "Restored the previous GNOME Terminal font settings"
	fi
}

remove_mybash_data() {
	if [ -d "$MYBASHDIR" ]; then
		if [ "$KEEP_BREW_MANIFEST" -eq 1 ] && [ -f "$MYBASHDIR/installed-brew-formulae" ]; then
			print_colored "$YELLOW" "Removing mybash data directory while preserving installed-brew-formulae for retry..."
			for entry in "$MYBASHDIR"/* "$MYBASHDIR"/.*; do
				[ -e "$entry" ] || [ -L "$entry" ] || continue
				case $(basename -- "$entry") in
				. | .. | installed-brew-formulae) continue ;;
				esac
				rm -rf "$entry"
			done
			print_colored "$YELLOW" "Preserved $MYBASHDIR/installed-brew-formulae."
		else
			print_colored "$YELLOW" "Removing mybash data directory..."
			rm -rf "$MYBASHDIR"
			print_colored "$GREEN" "mybash data directory removed"
		fi
	fi
}

# Argument parsing
KEEP_DEPS=0
for ARG in "$@"; do
	case $ARG in
	--keep-deps)
		KEEP_DEPS=1
		;;
	-h | --help)
		printf '%s\n' "Usage: ./uninstall.sh [--keep-deps]"
		printf '%s\n' ""
		printf '%s\n' "  --keep-deps  Remove mybash configuration but keep installed software and fonts."
		exit 0
		;;
	*)
		printf 'Unknown option: %s\n' "$ARG" >&2
		exit 2
		;;
	esac
done

# Main execution
if [ "$KEEP_DEPS" -eq 0 ]; then
	determine_package_manager
	if [ -n "$PACKAGER" ] && [ "$PACKAGER" != "brew" ] && [ "$PACKAGER" != "nix-env" ]; then
		determine_sudo_command
	fi
	uninstall_dependencies
	uninstall_font
	uninstall_starship_and_fzf
else
	print_colored "$YELLOW" "Keeping installed software and fonts."
fi
remove_configs
restore_terminal_font
remove_mybash_data

print_colored "$GREEN" "Uninstallation complete. Please restart your shell for changes to take effect."
