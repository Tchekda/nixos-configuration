{ lib, pkgs, ... }:
let
  # Do not pass `./secrets/.env` directly: a path inside the flake resolves to
  # <flake-source>/mross/hockey-pen-stats/secrets/.env, and the unit only holds
  # a *textual* reference to it, so nix-gc (daily, --delete-older-than 10d)
  # collects the source tree ~10 days after the last rebuild and docker then
  # fails with "--env-file ...: no such file or directory".
  # Materialising the file as its own store path makes it a real reference of
  # the unit script, so the GC keeps it.
  envContents = builtins.readFile ./secrets/.env;
  envFile = pkgs.writeText "hockey-pen-stats.env" envContents;
in
{
  # A clean clone without `git-crypt unlock` would silently ship the encrypted
  # blob as the env file, which fails at runtime instead of at build time.
  assertions = [
    {
      assertion = builtins.match "([A-Za-z_][A-Za-z0-9_]*=[^\n]*\n?)+" envContents != null;
      message = "mross/hockey-pen-stats/secrets/.env is not plaintext KEY=VALUE lines; run `git-crypt unlock` before building.";
    }
  ];

  imports = [
    ../docker.nix
  ];
  systemd = {
    # The timer already retries every hour. Restarting on failure made a failing
    # login (hockeynet 429 / rate limit) loop every few seconds, which is what
    # kept the source IP throttled, so let a failed run wait for the next tick.
    services.docker-hockey-pen-stats.serviceConfig.Restart = lib.mkForce "no";

    timers.hockey-pen-stats = {
      description = "Refresh hockey-pen-stats data";

      timerConfig = {
        OnCalendar = "*-*-* *:00:00";
        Persistent = true;
        Unit = "docker-hockey-pen-stats.service";
      };

      wantedBy = [ "timers.target" ];
    };
  };
  virtualisation.oci-containers.containers."hockey-pen-stats" = {
    image = "ghcr.io/tchekda/hockeypenstats:main";
    # The tag is mutable (`:main`), and `--pull missing` would keep using
    # whatever image was first pulled, so CI builds would never reach the host.
    pull = "always";
    user = "60:60";
    volumes = [
      "/var/www/hockey-pen-stats/:/app/data"
    ];
    environmentFiles = [ envFile ];
  };
}
