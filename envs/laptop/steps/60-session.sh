# shellcheck shell=bash disable=SC2154
# greetd: autologin into niri after the LUKS prompt, tuigreet as fallback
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

if command -v niri-session >/dev/null 2>&1; then
  systemctl enable greetd.service
  log "greetd enabled: next boot logs $TARGET_USER into niri"
else
  warn "niri is not installed yet: run lib/bootstrap.sh laptop, then: sudo envs/laptop/post-install.sh session"
fi
