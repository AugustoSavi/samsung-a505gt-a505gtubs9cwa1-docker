package br.com.homeserver.apps;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.util.Log;

import java.text.Collator;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

/** Entrada de linha de comando: adb shell am broadcast -a br.com.homeserver.apps.EXPORTAR_APPS */
public class ExportAppsReceiver extends BroadcastReceiver {
    public static final String ACTION_EXPORTAR_APPS = "br.com.homeserver.apps.EXPORTAR_APPS";
    private static final String TAG = "AppsInstalados";

    @Override public void onReceive(Context context, Intent intent) {
        if (!ACTION_EXPORTAR_APPS.equals(intent.getAction())) return;
        PackageManager pm = context.getPackageManager();
        List<Row> rows = new ArrayList<>();
        for (PackageInfo info : pm.getInstalledPackages(0)) {
            ApplicationInfo app = info.applicationInfo;
            if (app == null) continue;
            rows.add(new Row(app.loadLabel(pm).toString(), info.packageName,
                    (app.flags & ApplicationInfo.FLAG_SYSTEM) != 0));
        }
        Collator collator = Collator.getInstance(new Locale("pt", "BR"));
        Collections.sort(rows, (a, b) -> collator.compare(a.name, b.name));

        Log.i(TAG, "Nome | Package | Sistema | Instalado");
        for (Row row : rows) {
            // Uma entrada por app preserva a tabela mesmo em terminais estreitos.
            Log.i(TAG, sanitize(row.name) + " | " + row.packageName + " | "
                    + (row.system ? "Sim" : "Não") + " | Sim");
        }
    }

    private static String sanitize(String value) {
        return value.replace("\n", " ").replace("\r", " ").replace("|", "/");
    }

    private static class Row {
        final String name, packageName;
        final boolean system;
        Row(String name, String packageName, boolean system) {
            this.name = name;
            this.packageName = packageName;
            this.system = system;
        }
    }
}
