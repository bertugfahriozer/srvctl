# TOKENS: SRVCTL_ROOT
# Besleyen: lib/init.sh — _init_step_chroot_bootid (/etc/systemd/system/srvctl-chroot-bootid.service).
# Açılışta her alanın chroot'una YALNIZ boot_id dosyasını salt okur bağlar. Kalıcılık /etc/fstab ile DEĞİL bununla:
# fstab satırı kiracının değiştirebildiği yolu izleyen kalıcı kök bağı bırakır. Her bağ srvctl'in korumalı
# yolundan geçer (alan kökü kök-yalnız değilse, hedef bağ/yazılabilir/kök olmayan ise o alan bağsız kalır).
#
# Alan listesi unit'e yazılmaz; srvctl komutu doğrulanmış alan adlarını (validate_domain) kendisi okur — unit adı/içeriği
# alan adı içermediğinden enjeksiyon yüzeyi yoktur. Alan başına FPM unit'leri (srvctl-fpm.service.tpl) bu unit'e
# 'After=' ile bağlanır; paylaşılan php<sürüm>-fpm unit'leri yukarıdaki 'Before=' ile (olmayan unit adı zararsızdır).
# BURAYA ProtectSystem=/PrivateMounts=/MountFlags= EKLEMEYİN: unit kendi mount namespace'inde çalışırsa kurduğu bağ
# ana namespace'te GÖRÜNMEZ.
[Unit]
Description=srvctl chroot boot_id baglarini kurar
After=local-fs.target
Before=php8.1-fpm.service php8.2-fpm.service php8.3-fpm.service php8.4-fpm.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart={{SRVCTL_ROOT}}/bin/srvctl domain bootid-restore

[Install]
WantedBy=multi-user.target
