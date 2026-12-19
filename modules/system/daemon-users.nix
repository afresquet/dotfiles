# Give launchd services separate identities so they can't read each other's state.
{
  flake.modules.darwin.daemon-users =
    { lib, config, ... }:
    let
      cfg = config.daemonUsers;
    in
    {
      options.daemonUsers = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              uid = lib.mkOption {
                type = lib.types.ints.between 1 499;
                description = ''
                  uid and gid of the daemon's user and group. Below 500 so macOS
                  keeps it off the login window, like its own daemon accounts.
                '';
              };
              home = lib.mkOption {
                type = lib.types.str;
                default = "/var/empty";
                description = "The user's home. Add it to `dirs` too if it should be created.";
              };
              dirs = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Directories created at activation and owned by the daemon.";
              };
              logs = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "The daemon's StandardOutPath/StandardErrorPath, owned by it.";
              };
            };
          }
        );
        default = { };
      };

      config =
        let
          uids = lib.mapAttrsToList (_: d: d.uid) cfg;
        in
        {
          assertions = [
            {
              assertion = lib.length uids == lib.length (lib.unique uids);
              message = "daemonUsers: duplicate uids configured; each macOS daemon user needs a unique uid.";
            }
          ];

          users = {
            knownUsers = lib.attrNames cfg;
            knownGroups = lib.attrNames cfg;
            users = lib.mapAttrs (name: d: {
              inherit (d) uid home;
              gid = d.uid;
              description = name;
              shell = "/usr/bin/false";
              isHidden = true;
            }) cfg;
            groups = lib.mapAttrs (name: d: {
              gid = d.uid;
              description = name;
            }) cfg;
          };

          # postActivation runs after user creation. Fix ownership once when migrating
          # from root. Use BSD stat explicitly because GNU stat interprets -f differently.
          system.activationScripts.postActivation.text = lib.mkAfter (
            lib.concatStrings (
              lib.mapAttrsToList (
                name: d:
                let
                  user = lib.escapeShellArg name;
                  owner = lib.escapeShellArg "${name}:${name}";
                in
                lib.concatMapStrings (
                  dir:
                  let
                    qdir = lib.escapeShellArg dir;
                  in
                  ''
                    if [ ! -d ${qdir} ]; then
                      install -d -m 0755 -o ${user} -g ${user} ${qdir}
                    elif [ "$(/usr/bin/stat -f %u ${qdir})" != ${toString d.uid} ]; then
                      chown -R ${owner} ${qdir}
                    fi
                  ''
                ) d.dirs
                + lib.concatMapStrings (
                  log:
                  let
                    qlog = lib.escapeShellArg log;
                    qparent = lib.escapeShellArg (builtins.dirOf log);
                  in
                  ''
                    install -d -m 0755 ${qparent}
                    touch ${qlog}
                    chown ${owner} ${qlog}
                  ''
                ) d.logs
              ) cfg
            )
          );
        };
    };
}
