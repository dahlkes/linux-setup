# shellcheck shell=bash disable=SC2154
# greetd: autologin into niri after the LUKS prompt, tuigreet as fallback; fish as login shell
# pkgs: greetd greetd-tuigreet
# Sourced by post-install.sh.
#
# The LUKS passphrase is the login: initial_session starts niri once per boot without a password.
# Logging out or a crashed session falls back to tuigreet. hypridle (myLinuxConfig) locks on
# suspend and lid close. niri itself is installed by myLinuxConfig, so before the bootstrap this
# step only writes the config and leaves greetd off.

step_packages

put /etc/greetd/config.toml <<EOF
# Managed by myLinuxSetup (envs/laptop/steps/60-session.sh)
[terminal]
vt = 1

[default_session]
command = "tuigreet --time --remember --asterisks --cmd niri-session"
user = "greeter"

[initial_session]
command = "niri-session"
user = "$TARGET_USER"
EOF

# fish as login shell. niri-session starts through it ($SHELL -l), so the session environment
# (PATH with ~/.local/bin, from fish's conf.d/env.fish) comes from the same place as in terminals.
# fish is installed by myLinuxConfig; ~/.bash_profile sets the same PATH in case bash stays.
fish=/usr/bin/fish
if [ -x "$fish" ] && grep -x "$fish" /etc/shells >/dev/null; then
  if [ "$(getent passwd "$TARGET_USER" | cut -d: -f7)" != "$fish" ]; then
    usermod -s "$fish" "$TARGET_USER"
    log "login shell of $TARGET_USER is now fish (takes effect at the next login)"
  fi
else
  warn "fish is not installed yet: login shell stays as it is (rerun this step after the bootstrap)"
fi

if command -v niri-session >/dev/null 2>&1; then
  systemctl enable greetd.service
  log "greetd enabled: next boot logs $TARGET_USER into niri"
else
  warn "niri is not installed yet: run lib/bootstrap.sh laptop, then: sudo envs/laptop/post-install.sh session"
fi
