# mpris-service types every JS number in the track metadata as a double, so
# Feishin publishes xesam:trackNumber (and discNumber, useCount) as `d` where
# MPRIS specifies int32. BlueZ's RegisterPlayer rejects the whole player over
# it ("Invalid arguments"), so mpris-proxy can't register Feishin, nor
# playerctld, which mirrors its metadata. Without a player, Bluetooth
# headphones never learn that anything plays: AirPods then send Play for every
# stem press and never Next or Previous. Type the spec's integer keys as int32.
# The build fails once mpris-service's guess changes.
_final: prev: {
  feishin = prev.feishin.overrideAttrs (old: {
    preBuild = ''
          substituteInPlace node_modules/mpris-service/dist/interfaces/types.js --replace-fail \
            "  } else if (typeof value === 'number') {" \
            "  } else if (['xesam:trackNumber', 'xesam:discNumber', 'xesam:useCount', 'xesam:audioBPM'].includes(key) && Number.isInteger(value)) {
        return 'i';
      } else if (typeof value === 'number') {"
    ''
    + (old.preBuild or "");
  });
}
