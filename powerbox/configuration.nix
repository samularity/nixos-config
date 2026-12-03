{ config, lib, pkgs, ... }:

{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ./disk-config.nix
      ./home-assi.nix
    ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Keep only the last 10 generations in the boot menu (/boot is 500M)
  boot.loader.systemd-boot.configurationLimit = 10;

  # Remote LUKS unlock via SSH in the (systemd-based) initrd.
  # Unlock with:  ssh -p 2222 root@192.168.178.5   -> enter passphrase
  boot.initrd = {
    availableKernelModules = [ "e1000e" ]; # NIC driver must be in the initrd
    network = {
      enable = true; # runs systemd-networkd inside the initrd
      flushBeforeStage2 = false; # keep the address when stage 2 takes over
      ssh = {
        enable = true;
        port = 2222; # separate port, the initrd has its own host key
        hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
        # Force every login to answer the pending password prompts and then
        # continue booting (replacement for the old cryptsetup-askpass shell).
        authorizedKeys = map (k: ''command="systemctl default" ${k}'')
          config.users.users.root.openssh.authorizedKeys.keys;
      };
    };
    # Static IP for the initrd, same as stage 2 (replaces the old `ip=` kernel
    # parameter). NixOS auto-generates a "40-eno1" from networking.interfaces,
    # but without the gateway; networkd uses the first match, so "10-" wins.
    systemd.network.networks."10-eno1" = {
      matchConfig.Name = "eno1";
      address = [ "192.168.178.5/24" ];
      routes = [ { Gateway = "192.168.178.1"; } ];
      networkConfig.DHCP = "no";
    };
  };



services.openssh = {
  enable = true;
  settings.PasswordAuthentication = false;
  settings.KbdInteractiveAuthentication = false;
};

  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF04U/97+gvDNY7q2dp8MrzEtU7Idbuf5hbJHUtCfixJ sam"
  ];
   networking.hostName = "powerbox"; # Define your hostname.

  # Disable DHCP globally for this host so only the configured static
  # addresses are applied (overrides `networking.useDHCP` default from
  # `hardware-configuration.nix`).
  networking.useDHCP = false;


networking.interfaces.eno1.useDHCP = false;
networking.interfaces.eno1.ipv4.addresses = [{
  address = "192.168.178.5";
  prefixLength = 24; # e.g., 24 for 255.255.255.0
}];
networking.defaultGateway = "192.168.178.1";

# Disable NetworkManager so the static `networking.interfaces` configuration
# for `eno1` is applied directly (NetworkManager may override static interface
# settings and client DNS). Power users can enable NetworkManager and use its
# connection profiles instead.
networking.networkmanager.enable = false;

# Use the local AdGuard Home instance as primary resolver, with a public
# fallback. This overrides `networking.nameservers` from `common.nix`.
networking.nameservers = [ "192.168.178.1" "8.8.8.8" ];

#services.avahi = {
#  enable = true;
#  publish = {
#    enable = true;
#    userServicesEnabled = true;
#  };
#};
# Optional: Enable nss-mdns for .local resolution in all applications
#nixpkgs.config.nssmdns.enable = true;


nix.gc = {
  automatic = true;
  dates = "weekly";
  options = "--delete-older-than 30d";
};
nix.settings.auto-optimise-store = true;

# Daily: rebuild from whatever is pushed to GitHub (incl. its flake.lock).
# Update flow: bump inputs + test on murks -> push -> powerbox follows overnight.
system.autoUpgrade = {
  enable = true;
  flake = "github:samularity/nixos-config#powerbox";
  dates = "04:40";
  randomizedDelaySec = "30min";
  # Never reboot automatically: the disks need a manual LUKS unlock via SSH.
  # Kernel/initrd updates take effect on the next manual reboot.
  allowReboot = false;
};

services.adguardhome = {
  enable = true;
  mutableSettings = true;
  settings = {
    http = {
      # You can select any ip and port, just make sure to open firewalls where needed
      address = "0.0.0.0:3688";
    };
    dns = {
      bind_hosts = [ "192.168.178.5" ];
      upstream_dns = [
        # Local names (and search-domain lookups like "x.com.fritz.box")
        # go to the Fritzbox, everything else encrypted to public resolvers.
        "[/fritz.box/lan/]192.168.178.1"
        "https://dns.quad9.net/dns-query"
        "https://cloudflare-dns.com/dns-query"
      ];
      # Plain-IP resolvers used to look up the DoH hostnames above
      bootstrap_dns = [ "9.9.9.9" "1.1.1.1" ];
      # Used if all upstreams fail
      fallback_dns = [ "9.9.9.9" "1.1.1.1" ];
      # Reverse lookups for LAN IPs -> device names in the query log
      use_private_ptr_resolvers = true;
      local_ptr_upstreams = [ "192.168.178.1" ];
      # Default is 20 qps per /24, i.e. shared by the whole LAN -> random
      # failures once every device uses AdGuard. Only reachable from LAN anyway.
      ratelimit = 0;
      # Answer expired cache entries immediately, refresh in the background
      cache_optimistic = true;
    };
    filtering = {
      protection_enabled = true;
      filtering_enabled = true;
      parental_enabled = false;  # Parental control-based DNS requests filtering.
      safe_search = {
        enabled = false;  # Enforcing "Safe search" option for search engines, when possible.
      };
    };
    # The following notation uses map
    # to not have to manually create {enabled = true; url = "";} for every filter
    # This is, however, fully optional
    filters = map(url: { enabled = true; url = url; }) [
      "https://easylist.to/easylist/easylist.txt" # easylist germany
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_6.txt"  # Dandelion Sprout's Game Console Adblock List
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_60.txt"  # HaGeZi's Xiaomi Tracker Blocklist
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_9.txt"  # The Big List of Hacked Malware Web Sites
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_11.txt"  # malicious url blocklist
      "https://filters.adtidy.org/extension/ublock/filters/11.txt" # adtidy android
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_59.txt" # adguard DNS
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_3.txt" # peter Lowes Blocklist
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_51.txt" # HaGeZi Pro++
    ];
  };
};
networking.firewall = {
    interfaces.eno1 = {
        allowedTCPPorts = [ 3688 ];
        allowedUDPPorts = [ 53 ];
    };
};





  # Define a user account. Don't forget to set a password with ‘passwd’.
  # users.users.alice = {
  #   isNormalUser = true;
  #   extraGroups = [ "wheel" ]; # Enable ‘sudo’ for the user.
  #   packages = with pkgs; [
  #     firefox
  #     tree
  #   ];
  # };


  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  system.stateVersion = "23.11"; # dont touch
}
