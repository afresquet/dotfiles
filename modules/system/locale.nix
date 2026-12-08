{
  flake.modules.nixos.locale = {
    time.timeZone = "Europe/Madrid";

    i18n.defaultLocale = "en_US.UTF-8";
  };
}
