#!/bin/sh

set -eu

SCRIPT_DIR=$(unset CDPATH && cd -- "$(dirname -- "$0")" && pwd -P)
OS_NAME=$(uname -s 2>/dev/null || echo unknown)
MYBASHDIR="$HOME/.local/share/mybash"
NERD_FONT_FAMILY="JetBrainsMono Nerd Font"
NERD_FONT_SIZE=12
NERD_FONT_URL="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz"

if command -v tput >/dev/null 2>&1 && [ -t 1 ] && [ -n "${TERM:-}" ]; then
	RC=$(tput sgr0 2>/dev/null || true)
	RED=$(tput setaf 1 2>/dev/null || true)
	YELLOW=$(tput setaf 3 2>/dev/null || true)
	GREEN=$(tput setaf 2 2>/dev/null || true)
else
	RC=
	RED=
	YELLOW=
	GREEN=
fi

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
	elif [ -x "$HOME/.linuxbrew/bin/brew" ]; then
		printf '%s\n' "$HOME/.linuxbrew/bin/brew"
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

prepend_path_dir() {
	path_dir=$1
	[ -d "$path_dir" ] || return 0
	case ":$PATH:" in
	*":$path_dir:"*) ;;
	*)
		PATH="$path_dir:$PATH"
		export PATH
		;;
	esac
}

has_bash_completion() {
	for completion_file in \
		/opt/homebrew/etc/profile.d/bash_completion.sh \
		/usr/local/etc/profile.d/bash_completion.sh \
		/home/linuxbrew/.linuxbrew/etc/profile.d/bash_completion.sh \
		"$HOME/.linuxbrew/etc/profile.d/bash_completion.sh" \
		/usr/share/bash-completion/bash_completion \
		/etc/bash_completion; do
		if [ -f "$completion_file" ]; then
			return 0
		fi
	done
	return 1
}

has_linux_dep() {
	case $1 in
	bash-completion) has_bash_completion ;;
	tree) command_exists tree ;;
	multitail) command_exists multitail ;;
	fastfetch) command_exists fastfetch ;;
	neovim) command_exists nvim ;;
	trash-cli) command_exists trash-put ;;
	fzf) command_exists fzf ;;
	zoxide) command_exists zoxide ;;
	curl) command_exists curl ;;
	fontconfig) command_exists fc-list && command_exists fc-cache ;;
	tar) command_exists tar ;;
	xz) command_exists xz ;;
	*) return 1 ;;
	esac
}

missing_linux_deps() {
	missing=
	for dep in bash-completion tree multitail fastfetch neovim trash-cli fzf zoxide curl fontconfig tar xz; do
		if ! has_linux_dep "$dep"; then
			missing="${missing:+$missing }$dep"
		fi
	done
	printf '%s' "$missing"
}

map_linux_dep_pkg() {
	manager=$1
	dep=$2
	case $manager in
	nala | apt-get)
		case $dep in
		xz) printf '%s' xz-utils ;;
		*) printf '%s' "$dep" ;;
		esac
		;;
	emerge)
		case $dep in
		bash-completion) printf '%s' app-shells/bash-completion ;;
		tree) printf '%s' app-text/tree ;;
		multitail) printf '%s' app-text/multitail ;;
		fastfetch) printf '%s' app-misc/fastfetch ;;
		neovim) printf '%s' app-editors/neovim ;;
		trash-cli) printf '%s' app-misc/trash-cli ;;
		fzf) printf '%s' app-shells/fzf ;;
		zoxide) printf '%s' app-shells/zoxide ;;
		curl) printf '%s' net-misc/curl ;;
		fontconfig) printf '%s' media-libs/fontconfig ;;
		tar) printf '%s' app-arch/tar ;;
		xz) printf '%s' app-arch/xz-utils ;;
		*) printf '%s' "$dep" ;;
		esac
		;;
	nix-env)
		case $dep in
		tar) printf '%s' nixpkgs.gnutar ;;
		*) printf '%s' "nixpkgs.$dep" ;;
		esac
		;;
	brew)
		case $dep in
		bash-completion) printf '%s' bash-completion@2 ;;
		tar) printf '%s' gnu-tar ;;
		*) printf '%s' "$dep" ;;
		esac
		;;
	*)
		printf '%s' "$dep"
		;;
	esac
}

map_linux_deps_pkgs() {
	manager=$1
	shift
	mapped=
	for dep in "$@"; do
		pkg=$(map_linux_dep_pkg "$manager" "$dep")
		mapped="${mapped:+$mapped }$pkg"
	done
	printf '%s' "$mapped"
}

print_immutable_missing_hint() {
	missing=$1
	print_colored "$YELLOW" "Immutable Linux detected; skipping system package manager."
	print_colored "$YELLOW" "Missing optional dependencies: $missing"
	if command_exists rpm-ostree || [ -e /run/ostree-booted ]; then
		print_colored "$YELLOW" "Install them with Homebrew (recommended), distrobox, or rpm-ostree install."
	elif command_exists transactional-update; then
		print_colored "$YELLOW" "Install them with Homebrew (recommended), distrobox, or transactional-update pkg install."
	elif [ "$(os_release_value ID 2>/dev/null || true)" = "nixos" ]; then
		print_colored "$YELLOW" "Add them to your NixOS/Home Manager configuration or install with nix profile install."
	else
		print_colored "$YELLOW" "Install them with Homebrew (recommended), distrobox, or uv tool install trash-cli."
	fi
	print_colored "$YELLOW" "Continuing with user-space setup in \$HOME..."
}

sudo_cmd() {
	if command_exists sudo; then
		sudo "$@"
	elif command_exists doas && [ -f /etc/doas.conf ]; then
		doas "$@"
	else
		su -c "$*"
	fi
}

ensure_homebrew_macos() {
	brew_path=$(find_brew 2>/dev/null || true)
	if [ -z "$brew_path" ]; then
		if ! command_exists curl; then
			print_colored "$RED" "curl is required to install Homebrew on macOS."
			return 1
		fi

		print_colored "$YELLOW" "Installing Homebrew..."
		/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
		brew_path=$(find_brew 2>/dev/null || true)
	fi

	if [ -z "$brew_path" ]; then
		print_colored "$RED" "Homebrew installation finished, but brew was not found."
		return 1
	fi

	brew_prefix=$("$brew_path" --prefix) || return $?
	PATH="$brew_prefix/bin:$brew_prefix/sbin:$PATH"
	export PATH
	hash -r 2>/dev/null || true
}

record_installed_brew_formula() {
	[ "$OS_NAME" = Linux ] || return 0
	brew_prefix=$1
	formula=$2
	[ -n "$brew_prefix" ] || return 0
	manifest="$MYBASHDIR/installed-brew-formulae"
	record=$(printf '%s\t%s' "$brew_prefix" "$formula")
	mkdir -p "$MYBASHDIR"
	if [ ! -f "$manifest" ] || ! grep -qxF "$record" "$manifest"; then
		printf '%s\n' "$record" >>"$manifest"
	fi
}

brew_install_missing() {
	brew_bin=$(find_brew 2>/dev/null || echo brew)
	brew_prefix=$("$brew_bin" --prefix 2>/dev/null || true)
	brew_missing=
	for formula in "$@"; do
		if ! "$brew_bin" list --formula "$formula" >/dev/null 2>&1; then
			brew_missing="${brew_missing:+$brew_missing }$formula"
		fi
	done

	if [ -n "$brew_missing" ]; then
		brew_rc=0
		# shellcheck disable=SC2086
		"$brew_bin" install $brew_missing || brew_rc=$?
		if [ "$OS_NAME" = Linux ] && [ -n "$brew_prefix" ]; then
			record_rc=0
			for formula in $brew_missing; do
				if "$brew_bin" list --formula "$formula" >/dev/null 2>&1; then
					record_installed_brew_formula "$brew_prefix" "$formula" || {
						record_rc=$?
						print_colored "$YELLOW" "Warning: failed to record '$formula' in $MYBASHDIR/installed-brew-formulae."
					}
				fi
			done
			[ "$brew_rc" -ne 0 ] || brew_rc=$record_rc
		fi
		return "$brew_rc"
	fi
}

brew_install_cask_if_available() {
	cask=$1
	if brew info --cask "$cask" >/dev/null 2>&1 &&
		! brew list --cask "$cask" >/dev/null 2>&1; then
		brew install --cask "$cask"
	fi
}

prepare_bash_completion_macos() {
	if brew list --formula bash-completion >/dev/null 2>&1 &&
		! brew list --formula bash-completion@2 >/dev/null 2>&1; then
		print_colored "$YELLOW" "Unlinking bash-completion 1.x before installing bash-completion@2..."
		brew unlink bash-completion
	fi
}

install_dependencies_macos() {
	ensure_homebrew_macos || return $?

	print_colored "$YELLOW" "Installing macOS dependencies with Homebrew..."
	prepare_bash_completion_macos || return $?
	brew_install_missing bash bash-completion@2 tree multitail fastfetch neovim trash fzf zoxide starship || return $?
	brew_install_cask_if_available font-meslo-lg-nerd-font
}

ensure_homebrew_bash_macos() {
	[ "$OS_NAME" = Darwin ] || return 0

	ensure_homebrew_macos || return $?
	brew_prefix=$(brew --prefix) || return $?
	brew_bash="$brew_prefix/bin/bash"

	if [ ! -x "$brew_bash" ]; then
		print_colored "$RED" "Homebrew Bash was not found at $brew_bash."
		return 1
	fi

	if ! grep -qxF "$brew_bash" /etc/shells; then
		print_colored "$YELLOW" "Adding $brew_bash to /etc/shells..."
		printf '%s\n' "$brew_bash" | sudo tee -a /etc/shells >/dev/null || return $?
	fi

	if [ "${SHELL:-}" != "$brew_bash" ]; then
		print_colored "$YELLOW" "Changing default shell to $brew_bash..."
		chsh -s "$brew_bash"
	fi
}

install_dependencies_linux() {
	prepend_path_dir "$HOME/.local/bin"
	brew_path=$(find_brew 2>/dev/null || true)
	if [ -n "$brew_path" ]; then
		brew_prefix=$("$brew_path" --prefix 2>/dev/null || true)
		if [ -n "$brew_prefix" ]; then
			prepend_path_dir "$brew_prefix/sbin"
			prepend_path_dir "$brew_prefix/bin"
			hash -r 2>/dev/null || true
		fi
	fi

	missing=$(missing_linux_deps)
	if [ -z "$missing" ]; then
		print_colored "$GREEN" "All Linux dependencies are already available."
		return 0
	fi

	if is_immutable_linux; then
		if [ -n "$brew_path" ]; then
			# shellcheck disable=SC2086
			brew_pkgs=$(map_linux_deps_pkgs brew $missing)
			print_colored "$YELLOW" "Immutable Linux detected; installing missing dependencies with Homebrew: $brew_pkgs"
			# shellcheck disable=SC2086
			if ! brew_install_missing $brew_pkgs; then
				print_colored "$YELLOW" "Some Homebrew packages failed to install; continuing with user-space setup."
			fi
			missing=$(missing_linux_deps)
			if [ -n "$missing" ]; then
				print_immutable_missing_hint "$missing"
			fi
			return 0
		fi
		print_immutable_missing_hint "$missing"
		return 0
	fi

	if command_exists nala; then
		# shellcheck disable=SC2086
		pkgs=$(map_linux_deps_pkgs nala $missing)
		# shellcheck disable=SC2086
		sudo_cmd nala install -y $pkgs
	elif command_exists apt-get; then
		# shellcheck disable=SC2086
		pkgs=$(map_linux_deps_pkgs apt-get $missing)
		sudo_cmd apt-get update || return $?
		# shellcheck disable=SC2086
		sudo_cmd apt-get install -y $pkgs
	elif command_exists dnf; then
		# shellcheck disable=SC2086
		pkgs=$(map_linux_deps_pkgs dnf $missing)
		# shellcheck disable=SC2086
		sudo_cmd dnf install -y $pkgs
	elif command_exists yum; then
		# shellcheck disable=SC2086
		pkgs=$(map_linux_deps_pkgs yum $missing)
		# shellcheck disable=SC2086
		sudo_cmd yum install -y $pkgs
	elif command_exists pacman; then
		# shellcheck disable=SC2086
		pkgs=$(map_linux_deps_pkgs pacman $missing)
		# shellcheck disable=SC2086
		sudo_cmd pacman -S --needed $pkgs
	elif command_exists zypper; then
		# shellcheck disable=SC2086
		pkgs=$(map_linux_deps_pkgs zypper $missing)
		# shellcheck disable=SC2086
		sudo_cmd zypper install -y $pkgs
	elif command_exists emerge; then
		# shellcheck disable=SC2086
		pkgs=$(map_linux_deps_pkgs emerge $missing)
		# shellcheck disable=SC2086
		sudo_cmd emerge --ask=n $pkgs
	elif command_exists xbps-install; then
		# shellcheck disable=SC2086
		pkgs=$(map_linux_deps_pkgs xbps-install $missing)
		# shellcheck disable=SC2086
		sudo_cmd xbps-install -Sy $pkgs
	elif [ -n "$brew_path" ]; then
		# shellcheck disable=SC2086
		brew_pkgs=$(map_linux_deps_pkgs brew $missing)
		# shellcheck disable=SC2086
		brew_install_missing $brew_pkgs
	elif command_exists nix-env; then
		# shellcheck disable=SC2086
		pkgs=$(map_linux_deps_pkgs nix-env $missing)
		# shellcheck disable=SC2086
		if ! nix-env -iA $pkgs; then
			print_colored "$YELLOW" "nix-env install failed (flakes-only system?). Continuing with user-space setup."
		fi
	else
		print_colored "$RED" "Can't find a supported package manager."
		return 1
	fi
}

install_dependencies() {
	case $OS_NAME in
	Darwin)
		install_dependencies_macos
		;;
	Linux)
		install_dependencies_linux
		;;
	*)
		print_colored "$RED" "Unsupported operating system: $OS_NAME"
		return 1
		;;
	esac
}

install_starship_linux() {
	[ "$OS_NAME" = Linux ] || return 0

	if command_exists starship || [ -x "$HOME/.local/bin/starship" ]; then
		return 0
	fi

	if ! command_exists curl || ! command_exists tar; then
		print_colored "$YELLOW" "curl or tar not found; skipping Starship installation."
		return 0
	fi

	print_colored "$YELLOW" "Installing Starship..."
	mkdir -p "$HOME/.local/bin"
	starship_installer=$(mktemp)
	if ! curl -fsSL https://starship.rs/install.sh -o "$starship_installer"; then
		rm -f "$starship_installer"
		print_colored "$RED" "Failed to download the Starship installer."
		return 1
	fi
	if ! sh "$starship_installer" -y -b "$HOME/.local/bin"; then
		rm -f "$starship_installer"
		print_colored "$RED" "Starship installation failed."
		return 1
	fi
	rm -f "$starship_installer"
}

install_nerd_font_linux() {
	[ "$OS_NAME" = Linux ] || return 0

	font_dir="$HOME/.local/share/fonts/JetBrainsMonoNerdFont"
	if command_exists fc-list && fc-list 2>/dev/null | grep -qi "$NERD_FONT_FAMILY"; then
		return 0
	fi
	if [ -d "$font_dir" ]; then
		for font_file in "$font_dir"/JetBrainsMonoNerdFont-*.ttf; do
			if [ -f "$font_file" ]; then
				return 0
			fi
		done
	fi

	if ! command_exists curl || ! command_exists tar || ! command_exists xz; then
		print_colored "$YELLOW" "curl, tar, or xz not found; skipping $NERD_FONT_FAMILY installation."
		return 0
	fi

	print_colored "$YELLOW" "Installing $NERD_FONT_FAMILY..."
	font_temp_dir=$(mktemp -d)
	font_archive="$font_temp_dir/JetBrainsMono.tar.xz"
	font_unpack_dir="$font_temp_dir/unpacked"
	mkdir -p "$font_unpack_dir" "$font_dir"

	if ! curl -fsSL "$NERD_FONT_URL" -o "$font_archive"; then
		rm -rf "$font_temp_dir"
		print_colored "$RED" "Failed to download $NERD_FONT_FAMILY."
		return 1
	fi
	if ! tar -xJf "$font_archive" -C "$font_unpack_dir"; then
		rm -rf "$font_temp_dir"
		print_colored "$RED" "Failed to extract $NERD_FONT_FAMILY."
		return 1
	fi

	find "$font_unpack_dir" -type f -name 'JetBrainsMonoNerdFont-*.ttf' -exec cp {} "$font_dir"/ \;
	font_found=
	for font_file in "$font_dir"/*.ttf; do
		if [ -f "$font_file" ]; then
			font_found=1
			break
		fi
	done
	rm -rf "$font_temp_dir"

	if [ -z "$font_found" ]; then
		print_colored "$RED" "No standard JetBrainsMono Nerd Font files were found in the archive."
		return 1
	fi

	if command_exists fc-cache; then
		fc-cache -f >/dev/null 2>&1 || true
	fi
	print_colored "$GREEN" "$NERD_FONT_FAMILY installed."
}

configure_terminal_font_linux() {
	[ "$OS_NAME" = Linux ] || return 0

	if ! command_exists gsettings; then
		print_colored "$YELLOW" "Set your terminal font to '$NERD_FONT_FAMILY' manually."
		return 0
	fi

	terminal_schemas=$(gsettings list-schemas 2>/dev/null || true)
	terminal_configured=0

	if printf '%s\n' "$terminal_schemas" | grep -q '^org.gnome.Ptyxis$'; then
		ptyxis_use_system=$(gsettings get org.gnome.Ptyxis use-system-font 2>/dev/null || true)
		ptyxis_font_name=$(gsettings get org.gnome.Ptyxis font-name 2>/dev/null || true)
		if [ -n "$ptyxis_use_system" ] && [ -n "$ptyxis_font_name" ]; then
			ptyxis_backup="$MYBASHDIR/terminal-font-ptyxis.backup"
			if [ ! -f "$ptyxis_backup" ]; then
				{
					printf 'use-system-font=%s\n' "$ptyxis_use_system"
					printf 'font-name=%s\n' "$ptyxis_font_name"
				} >"$ptyxis_backup"
			fi
			if gsettings set org.gnome.Ptyxis use-system-font false 2>/dev/null &&
				gsettings set org.gnome.Ptyxis font-name "$NERD_FONT_FAMILY $NERD_FONT_SIZE" 2>/dev/null; then
				terminal_configured=1
			fi
		fi
	fi

	if printf '%s\n' "$terminal_schemas" | grep -q '^org.gnome.Terminal.ProfilesList$'; then
		gnome_profile=$(gsettings get org.gnome.Terminal.ProfilesList default 2>/dev/null | tr -d "'" || true)
		if [ -n "$gnome_profile" ]; then
			gnome_schema="org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:$gnome_profile/"
			gnome_use_system=$(gsettings get "$gnome_schema" use-system-font 2>/dev/null || true)
			gnome_font=$(gsettings get "$gnome_schema" font 2>/dev/null || true)
			if [ -n "$gnome_use_system" ] && [ -n "$gnome_font" ]; then
				gnome_backup="$MYBASHDIR/terminal-font-gnome.backup"
				if [ ! -f "$gnome_backup" ]; then
					{
						printf 'profile=%s\n' "$gnome_profile"
						printf 'use-system-font=%s\n' "$gnome_use_system"
						printf 'font=%s\n' "$gnome_font"
					} >"$gnome_backup"
				fi
				if gsettings set "$gnome_schema" use-system-font false 2>/dev/null &&
					gsettings set "$gnome_schema" font "$NERD_FONT_FAMILY $NERD_FONT_SIZE" 2>/dev/null; then
					terminal_configured=1
				fi
			fi
		fi
	fi

	if [ "$terminal_configured" -eq 1 ]; then
		print_colored "$GREEN" "Configured the terminal to use $NERD_FONT_FAMILY."
	else
		print_colored "$YELLOW" "Set your terminal font to '$NERD_FONT_FAMILY' manually."
	fi
}

backup_existing() {
	target=$1
	if [ -e "$target" ] || [ -L "$target" ]; then
		backup="$target.bak.$(date +%Y%m%d%H%M%S)"
		mv "$target" "$backup"
		print_colored "$YELLOW" "Backed up $target to $backup"
	fi
}

link_file() {
	source=$1
	target=$2
	target_dir=$(dirname -- "$target")

	mkdir -p "$target_dir"

	if [ -L "$target" ]; then
		if [ "$(readlink "$target")" = "$source" ]; then
			return 0
		fi
		rm "$target"
	elif [ -e "$target" ]; then
		backup_existing "$target"
	fi

	ln -s "$source" "$target"
	print_colored "$GREEN" "Linked $target"
}

ensure_bash_profile_sources_bashrc() {
	[ "$OS_NAME" = Darwin ] || return 0

	profile=$HOME/.bash_profile
	if [ -f "$profile" ] && grep -q 'HOME/.bashrc' "$profile"; then
		return 0
	fi

	{
		printf '\n# Source .bashrc for interactive bash shells\n'
		printf '%s\n' "if [ -f \"\$HOME/.bashrc\" ]; then"
		printf '%s\n' ". \"\$HOME/.bashrc\""
		printf 'fi\n'
	} >>"$profile"
	print_colored "$GREEN" "Updated $profile to source .bashrc"
}

ensure_bash_profile_brew_shellenv() {
	[ "$OS_NAME" = Darwin ] || return 0

	profile=$HOME/.bash_profile
	if [ -f "$profile" ] && grep -q 'brew shellenv' "$profile"; then
		return 0
	fi

	{
		printf '\n# Configure Homebrew for login shells\n'
		printf 'if [ -x /opt/homebrew/bin/brew ]; then\n'
		printf '%s\n' "eval \"\$(/opt/homebrew/bin/brew shellenv)\""
		printf 'elif [ -x /usr/local/bin/brew ]; then\n'
		printf '%s\n' "eval \"\$(/usr/local/bin/brew shellenv)\""
		printf 'fi\n'
	} >>"$profile"
	print_colored "$GREEN" "Updated $profile with Homebrew shellenv"
}

install_configs() {
	mkdir -p "$MYBASHDIR"
	resolved_mybashdir=$(unset CDPATH && cd -- "$MYBASHDIR" && pwd -P)
	if [ "$SCRIPT_DIR" != "$resolved_mybashdir" ]; then
		cp -p "$SCRIPT_DIR/.bashrc" "$MYBASHDIR/.bashrc"
		cp -p "$SCRIPT_DIR/starship.toml" "$MYBASHDIR/starship.toml"
		cp -p "$SCRIPT_DIR/config.jsonc" "$MYBASHDIR/config.jsonc"
		cp -p "$SCRIPT_DIR/README.md" "$MYBASHDIR/README.md"
		cp -p "$SCRIPT_DIR/setup.sh" "$MYBASHDIR/setup.sh"
		cp -p "$SCRIPT_DIR/uninstall.sh" "$MYBASHDIR/uninstall.sh"
		cp -p "$SCRIPT_DIR/starship-theme" "$MYBASHDIR/starship-theme"
		chmod +x "$MYBASHDIR/setup.sh" "$MYBASHDIR/uninstall.sh" "$MYBASHDIR/starship-theme"
	fi

	had_custom_bashrc=0
	if [ -e "$HOME/.bashrc" ] && [ ! -L "$HOME/.bashrc" ]; then
		had_custom_bashrc=1
	fi

	link_file "$MYBASHDIR/.bashrc" "$HOME/.bashrc"
	link_file "$MYBASHDIR/starship.toml" "$HOME/.config/starship.toml"
	link_file "$MYBASHDIR/config.jsonc" "$HOME/.config/fastfetch/config.jsonc"
	link_file "$MYBASHDIR/starship-theme" "$HOME/.local/bin/starship-theme"
	if [ "$had_custom_bashrc" -eq 1 ]; then
		print_colored "$YELLOW" "Move any host-specific entries from your ~/.bashrc backup into ~/.bashrc.local to keep them across updates."
	fi
	if ! ensure_homebrew_bash_macos; then
		print_colored "$YELLOW" "Skipping default shell switch to Homebrew Bash."
	fi
	ensure_bash_profile_brew_shellenv
	ensure_bash_profile_sources_bashrc
}

case $OS_NAME in
Darwin | Linux) ;;
*)
	print_colored "$RED" "Unsupported operating system: $OS_NAME"
	exit 1
	;;
esac

if ! install_dependencies; then
	print_colored "$YELLOW" "Dependency installation reported an error; continuing with user-space setup."
fi
install_starship_linux
install_nerd_font_linux
install_configs
configure_terminal_font_linux

print_colored "$GREEN" "Installation complete. Restart your shell or run: source ~/.bashrc"
