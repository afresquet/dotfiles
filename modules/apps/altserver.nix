# AltServer refreshes AltStore's sideloaded iPhone apps over Wi-Fi. On macOS
# it takes the Apple sign-in (anisette) data from the system itself, so it
# needs no anisette server, and since 1.7 no Mail plug-in.
{ self, ... }:
{
  flake.modules.darwin.altserver = {
    imports = [ self.modules.darwin.homebrew ];

    homebrew.casks = [ "altserver" ];

    # A menu-bar app that only refreshes while it runs, which on a headless
    # machine nobody would start by hand: launchd starts it in the login
    # session and restarts it if it quits (or after it updates itself).
    launchd.user.agents.altserver.serviceConfig = {
      ProgramArguments = [ "/Applications/AltServer.app/Contents/MacOS/AltServer" ];
      KeepAlive = true;
      RunAtLoad = true;
      ProcessType = "Interactive";
      LimitLoadToSessionType = "Aqua";
    };
  };
}
