#!/data/data/com.termux/files/usr/bin/sh
# One-off: install adb in Termux and register the boot hook that starts the
# projector's auto-off watcher (/data/local/tmp/autooff.sh) as the shell user.
set -e
# Pin the official CDN mirror: a randomly picked one rate-limited us (429).
rm -f "$PREFIX/etc/termux/chosen_mirrors"
echo "deb https://packages-cf.termux.dev/apt/termux-main stable main" >"$PREFIX/etc/apt/sources.list"
apt-get update
# The bootstrap's libc++ is older than android-tools needs: upgrade first.
apt-get full-upgrade -y -o Dpkg::Options::=--force-confnew
apt-get install -y -o Dpkg::Options::=--force-confnew android-tools
mkdir -p ~/.termux/boot
cat >~/.termux/boot/autooff.sh <<'HOOK'
#!/data/data/com.termux/files/usr/bin/sh
# Termux:Boot runs this after boot. It reaches the projector's own adbd (network
# ADB is persisted on 5555) to start the watcher as the shell user, which may
# read CEC state and shut down; Termux itself may not.
for _ in $(seq 1 60); do
  adb connect localhost:5555 >/dev/null 2>&1
  [ "$(adb -s localhost:5555 get-state 2>/dev/null)" = device ] && break
  sleep 5
done
adb -s localhost:5555 shell 'setsid nohup sh /data/local/tmp/autooff.sh </dev/null >/dev/null 2>&1 &'
adb kill-server
HOOK
chmod 700 ~/.termux/boot/autooff.sh
echo "SETUP DONE - starting the watcher now (accept the debugging prompt)"
sh ~/.termux/boot/autooff.sh
echo "WATCHER STARTED"
