{ self, ... }:
{
  flake.modules.darwin.altserver = {
    imports = [ self.modules.darwin.homebrew ];

    homebrew.casks = [ "altserver" ];

    # AltServer only refreshes apps in a running login session. Relaunch it after updates.
    launchd.user.agents.altserver.serviceConfig = {
      ProgramArguments = [ "/Applications/AltServer.app/Contents/MacOS/AltServer" ];
      KeepAlive = true;
      RunAtLoad = true;
      ProcessType = "Interactive";
      LimitLoadToSessionType = "Aqua";
    };
  };
}
