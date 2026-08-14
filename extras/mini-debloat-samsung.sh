#!/usr/bin/env bash

# Execute com um dispositivo conectado e a depuração USB ativada.
# Os pacotes são removidos apenas para o usuário 0; o sistema pode restaurá-los
# com: adb shell cmd package install-existing <nome-do-pacote>

# Bixby e recursos inteligentes Samsung
adb shell pm uninstall --user 0 com.samsung.android.bixby.agent
adb shell pm uninstall --user 0 com.samsung.android.bixby.agent.dummy
adb shell pm uninstall --user 0 com.samsung.android.bixby.wakeup
adb shell pm uninstall --user 0 com.samsung.android.bixby.service
adb shell pm uninstall --user 0 com.samsung.android.app.settings.bixby
adb shell pm uninstall --user 0 com.samsung.systemui.bixby2
adb shell pm uninstall --user 0 com.samsung.android.bixbyvision.framework
adb shell pm uninstall --user 0 com.samsung.android.visionintelligence
adb shell pm uninstall --user 0 com.samsung.android.app.routines
adb shell pm uninstall --user 0 com.samsung.android.smartsuggestions

# Conteúdo, sugestões e telemetria Samsung
adb shell pm uninstall --user 0 com.samsung.android.app.spage             # Samsung Free
adb shell pm uninstall --user 0 com.samsung.android.app.tips
adb shell pm uninstall --user 0 com.samsung.android.mapsagent
adb shell pm uninstall --user 0 com.samsung.android.rubin.app
adb shell pm uninstall --user 0 com.samsung.storyservice
adb shell pm uninstall --user 0 com.samsung.android.ipsgeofence
adb shell pm uninstall --user 0 com.samsung.gpuwatchapp
adb shell pm uninstall --user 0 com.sec.android.diagmonagent
adb shell pm uninstall --user 0 com.samsung.android.dqagent
adb shell pm uninstall --user 0 com.samsung.android.knox.analytics.uploader

# Jogos, realidade aumentada e efeitos de câmera Samsung
adb shell pm uninstall --user 0 com.samsung.android.arzone
adb shell pm uninstall --user 0 com.samsung.android.game.gamehome
adb shell pm uninstall --user 0 com.samsung.android.game.gametools
adb shell pm uninstall --user 0 com.samsung.android.game.gos
adb shell pm uninstall --user 0 com.google.ar.core
adb shell pm uninstall --user 0 com.samsung.android.aremoji
adb shell pm uninstall --user 0 com.samsung.android.livestickers
adb shell pm uninstall --user 0 com.samsung.android.app.camera.sticker.facearavatar.preload
adb shell pm uninstall --user 0 com.samsung.android.app.dofviewer
adb shell pm uninstall --user 0 com.samsung.android.stickercenter

# Apps e serviços Samsung opcionais
adb shell pm uninstall --user 0 com.sec.android.app.samsungapps           # Galaxy Store
adb shell pm uninstall --user 0 com.sec.android.app.fm                    # Rádio FM
adb shell pm uninstall --user 0 com.samsung.android.app.dtv.sbtvd         # TV digital
adb shell pm uninstall --user 0 com.sec.android.usermanual
adb shell pm uninstall --user 0 com.samsung.shop
adb shell pm uninstall --user 0 com.samsung.android.app.watchmanagerstub  # Galaxy Wearable
adb shell pm uninstall --user 0 com.samsung.android.mateagent             # Galaxy Friends
adb shell pm uninstall --user 0 com.samsung.android.app.reminder
adb shell pm uninstall --user 0 com.samsung.android.app.taskedge
adb shell pm uninstall --user 0 com.sec.android.easyonehand

# Apps Google opcionais
adb shell pm uninstall --user 0 com.google.android.apps.youtube.music
adb shell pm uninstall --user 0 com.google.android.youtube
adb shell pm uninstall --user 0 com.google.android.googlequicksearchbox    # Pesquisa Google
adb shell pm uninstall --user 0 com.google.android.gm
adb shell pm uninstall --user 0 com.google.android.apps.maps
adb shell pm uninstall --user 0 com.google.android.apps.docs
adb shell pm uninstall --user 0 com.google.android.apps.tachyon           # Google Meet
adb shell pm uninstall --user 0 com.google.android.apps.photos
adb shell pm uninstall --user 0 com.google.android.videos                 # Google TV
# adb shell pm uninstall --user 0 com.android.chrome
adb shell pm uninstall --user 0 com.android.vending                       # Play Store
adb shell pm uninstall --user 0 com.google.android.projection.gearhead    # Android Auto

# Microsoft, navegadores e apps pré-instalados de parceiros
adb shell pm uninstall --user 0 com.microsoft.teams
adb shell pm uninstall --user 0 com.microsoft.skydrive                    # OneDrive
adb shell pm uninstall --user 0 com.opera.max.oem
adb shell pm uninstall --user 0 com.kwai.video
adb shell pm uninstall --user 0 com.shopee.br
adb shell pm uninstall --user 0 com.zhiliaoapp.musically                  # TikTok

# Meta/Facebook
adb shell pm uninstall --user 0 com.facebook.katana
adb shell pm uninstall --user 0 com.facebook.system
adb shell pm uninstall --user 0 com.facebook.services
adb shell pm uninstall --user 0 com.facebook.appmanager

# Jogos pré-instalados
adb shell pm uninstall --user 0 com.king.candycrushsaga
adb shell pm uninstall --user 0 com.odete.samsung
adb shell pm uninstall --user 0 com.oakever.arrows
adb shell pm uninstall --user 0 com.vitastudio.mahjong

# Conectividade, diagnósticos e ferramentas opcionais
adb shell pm uninstall --user 0 com.dsi.ant.sample.acquirechannels
adb shell pm uninstall --user 0 com.dsi.ant.server
adb shell pm uninstall --user 0 com.dsi.ant.service.socket
adb shell pm uninstall --user 0 com.dsi.ant.plugins.antplus               # ANT+
adb shell pm uninstall --user 0 com.android.egg
adb shell pm uninstall --user 0 com.android.traceur
