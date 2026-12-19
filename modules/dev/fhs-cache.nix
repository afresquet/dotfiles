# Untrusted users cannot add the project cache through the flake's nixConfig.
{ config, ... }:
{
  flake.modules.darwin.fhs-cache.determinateNix.customSettings = {
    extra-substituters = [ "https://attic.${config.meta.domain}/fhs" ];
    extra-trusted-public-keys = [ "fhs:epSm4+yTNG4yjz7xR0m2l7y8UefOIVhb+tS7yVJvIQo=" ];
  };
}
