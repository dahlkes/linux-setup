# shellcheck shell=bash disable=SC2154
# Locale with German formats, pacman defaults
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

# Colored, readable pacman output.
sed -i 's/^#Color$/Color/; s/^#VerbosePkgLists$/VerbosePkgLists/' /etc/pacman.conf
