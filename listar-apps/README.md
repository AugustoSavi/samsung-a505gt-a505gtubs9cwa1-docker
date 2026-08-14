# Apps instalados

APK Android mínimo, sem interface visual, que exporta os apps instalados no próprio celular para o terminal via ADB.

## Gerar e instalar

```bash
gradle :app:assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

O app precisa da permissão `QUERY_ALL_PACKAGES` para que a lista inclua todos os aplicativos instalados. Ele não cria ícone na tela inicial nem possui atividade visual.

O APK de depuração gerado neste computador está em `manual-build/apps-instalados.apk`.

## Exportar no terminal via ADB

Com o celular conectado, execute:

```bash
bash exportar-apps.sh
```

O script de uma linha dispara o receiver do APK, que escreve no Logcat uma linha por aplicativo, no formato `Nome | Package | Sistema | Instalado`.

