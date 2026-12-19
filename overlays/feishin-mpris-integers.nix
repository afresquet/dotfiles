# mpris-service encodes integer metadata as doubles. BlueZ rejects the
# entire player, including playerctld when it mirrors Feishin. Restore
# the MPRIS int32 types so headset controls work.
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
