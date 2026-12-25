# /etc/nixos/modules/desktop.nix
# { lib, pkgs, machineType ? "baremetal", ... }:
{ lib, pkgs, machineType ? "baremetal", ... }:

let
  isBaremetal = machineType == "baremetal";
in

{
  services.xserver.enable = true;

  services.xserver.videoDrivers = lib.optionals isBaremetal [ "amdgpu" ];
  services.xserver.deviceSection = lib.mkIf isBaremetal ''
    Option "PrimaryGPU" "true"
    BusID "PCI:3:0:0"
  '';

  hardware = lib.mkIf isBaremetal {
    graphics.enable = true;
    graphics.enable32Bit = true; # for Bottles/LINE
    graphics.extraPackages = with pkgs; [
      intel-media-driver
      intel-vaapi-driver
    ];

  };

  services.displayManager.sddm.enable = true;
  services.displayManager.sddm.wayland.enable = false;
  # 26.11 の Plasma 6.8 は Wayland 専用になり、X11 セッション (plasmax11) は無くなった。
  # 指定できるのは "plasma" (Wayland) / "xfce" / "sway" / "hyprland" など。
  # X11 固定にしたい場合は Cinnamon を既定にする（下の cinnamon の行を有効化）。
  services.displayManager.defaultSession = "plasma";
  # services.xserver.desktopManager.cinnamon.enable = true;
  # services.displayManager.defaultSession = "cinnamon";
  services.displayManager.sddm.settings.Users.RememberLastSession = false;
  services.desktopManager.plasma6.enable = true;

# services.greetd = {
#   enable = true;
#   settings = {
#     default_session = {
#       command = "${pkgs.greetd.tuigreet}/bin/tuigreet --time --remember --cmd Hyprland"; # デフォルト起動を指定
#       user = "greeter";
#     };
#   };
# };

  programs.sway = {
    enable = true;
    extraPackages = with pkgs; [
      kdePackages.krdp
      swaylock
      swayidle
      waybar
      wofi # ランチャー
    ];
  };

  services.xserver.desktopManager.xfce.enable = true; # ←これを追加

# # Xfceをより快適にするためのオプション（任意）
# environment.systemPackages = with pkgs; [
#   xfce.xfce4-pulseaudio-plugin # パネルで音量調節
#   xfce.xfce4-whiskermenu-plugin # Mintのようなメニュー
#   networkmanagerapplet         # ネットワーク管理
# ];

  # Hyprlandの有効化
  programs.hyprland = {
    enable = true;
    xwayland.enable = true; # X11アプリ用
  };

  # 必要な依存関係（これがないと画面共有などが動かない）
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-hyprland ];
  };

  # 必要なツール群
  environment.systemPackages = with pkgs; [
    waybar        # ステータスバー
    swaynotificationcenter # 通知
#   rofi-wayland  # アプリランチャー
    rofi
    kitty         # 推奨ターミナル
  # swww          # 壁紙管理
    awww          # 壁紙管理
  ];

  environment.sessionVariables = lib.mkIf isBaremetal {
    # KWIN_DRM_DEVICES / WLR_DRM_DEVICES は「:」区切りのリスト。
    # by-path の名前 (/dev/dri/by-path/pci-0000:03:00.0-card) は PCI アドレスに
    # コロンを含むため、そのまま書くと KWin が「:」で分割してしまい
    # "/dev/dri/by-path/pci-0000" "03" "00.0-card" ... という壊れたパスになる。
    # → コロンを含まない /dev/dri/cardN を使う。
    #    card0 = Radeon RX 6400 (amdgpu, 03:00.0) / card1 = Intel UHD 630 (i915, 00:02.0)
    #    （X11 で使っているモニタは RX 6400 側なので amdgpu を先頭＝プライマリにする）
    WLR_DRM_DEVICES = "/dev/dri/card0:/dev/dri/card1";
    KWIN_DRM_DEVICES = "/dev/dri/card0:/dev/dri/card1";
    LIBVA_DRIVER_NAME = "iHD";
    LIBVA_DRM_DEVICE = "/dev/dri/by-path/pci-0000:00:02.0-render";
  };

  # id=4451   modelname=deepseek-v4-pro   maxtokens=20000   [26-05-27 09:19 ( 41.1s)]
  # キーボードがUSであると半角/全角キーで「&#x60;」が出る
  # JP106配列なら半角/全角キーは別のキーコードを送る
  # 半角/全角キーで「&#x60;」が出るのであればキーボードがUSのはず
  # KDEのシステム設定 → 入力デバイス → キーボード → レイアウトを開き、  
  # もしUSだけなら、下の「追加」から日本語を加え、USを削除するか優先度を下げる
  # タスクバーのキーボード配列が（USではなく）JPになっているのが正常
  
  # タスクバー上のキーボードとキーボード配列の表示にはつねに注意する

  services.xserver.xkb = {
    layout = "jp";
    model = "jp106";
  # variant = "";
  # options = "ctrl:swapcaps"; # ここで入れ替えを指定
  };

  console.keyMap = "jp106";
  # コンソール（TTY）でも入れ替えを有効にしたい場合
# console.useXkbConfig = true;

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  services.printing.enable = true;
  programs.firefox.enable = true;

  fonts.packages = with pkgs; [
    noto-fonts-cjk-sans
    noto-fonts-cjk-serif
    noto-fonts-color-emoji
    nerd-fonts.jetbrains-mono
  ];

}
