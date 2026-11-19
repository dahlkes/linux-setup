# shellcheck shell=bash disable=SC2154
# Locale with German formats, console keymap, pacman defaults
# Sourced by post-install.sh (common.sh, lib.sh and the host file are loaded).

lang=${LANG_SYSTEM:-en_US.UTF-8}
formats=${LANG_FORMATS:-$lang}

changed=0
for l in "$lang" "$formats"; do
  if ! grep -q "^${l} " /etc/locale.gen; then
    sed -i "s/^#\s*${l} /${l} /" /etc/locale.gen
    changed=1
  fi
done
if [ "$changed" = 1 ]; then locale-gen; fi

put /etc/locale.conf <<EOF
LANG=$lang
LC_TIME=$formats
LC_NUMERIC=$formats
LC_MONETARY=$formats
LC_PAPER=$formats
LC_MEASUREMENT=$formats
LC_ADDRESS=$formats
LC_TELEPHONE=$formats
EOF

# Console keymap (also used by the LUKS prompt via sd-vconsole). The install writes it too, since
# archinstall gets an empty kb_layout (see render-config.py).
put /etc/vconsole.conf <<EOF
KEYMAP=${KEYMAP:-us}
FONT=default8x16
EOF
if [ "$PUT_CHANGED" = 1 ]; then mark_boot_dirty; fi

# Colored, readable pacman output.
sed -i 's/^#Color$/Color/; s/^#VerbosePkgLists$/VerbosePkgLists/' /etc/pacman.conf
