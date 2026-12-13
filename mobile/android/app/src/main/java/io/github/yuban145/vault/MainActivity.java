package io.github.yuban145.vault;

import android.content.ContentValues;
import android.content.ContentUris;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.provider.MediaStore;
import androidx.annotation.NonNull;
import com.yausername.ffmpeg.FFmpeg;
import com.yausername.youtubedl_android.YoutubeDL;
import com.yausername.youtubedl_android.YoutubeDLRequest;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import kotlin.Unit;
import org.json.JSONObject;

import java.io.*;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.*;

import static android.provider.MediaStore.MediaColumns.*;

public class MainActivity extends FlutterActivity {
    private static final String DIRECTORY = "Download/YtMusicVault/";
    private static final Uri DOWNLOADS = MediaStore.Downloads.EXTERNAL_CONTENT_URI;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final YoutubeDL engine = YoutubeDL.getInstance();
    private MethodChannel channel;
    private volatile String cancelled;
    private volatile String active;
    private volatile boolean closed;

    @Override public void configureFlutterEngine(@NonNull FlutterEngine flutter) {
        super.configureFlutterEngine(flutter);
        // Remove private work files left by a terminated process.
        File root = new File(getCacheDir(), "vault-work");
        File[] previous = root.listFiles();
        if (previous != null) {
            for (File child : previous) {
                if (child.getName().matches("[0-9]+")) clearWork(child);
            }
        }
        channel = new MethodChannel(flutter.getDartExecutor().getBinaryMessenger(),
                "io.github.yuban145.vault/media");
        channel.setMethodCallHandler(this::handle);
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "open":
                try {
                    Uri uri = Uri.parse(call.argument("uri"));
                    startActivity(new Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, getContentResolver().getType(uri))
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));
                    result.success(null);
                } catch (RuntimeException e) {
                    result.error("player", "文件已移动或没有兼容的播放器", null);
                }
                return;
            case "cancel":
                cancel(call.argument("key"));
                result.success(null);
                return;
            case "history":
            case "playlists":
            case "load":
            case "download":
                worker.execute(() -> {
                    try {
                        Object value = call.method.equals("history") ? history() : runMedia(call);
                        runOnUiThread(() -> result.success(value));
                    } catch (Exception e) {
                        // Downloader messages may contain signed URLs and private session data.
                        runOnUiThread(() -> result.error("media", "操作失败，请检查网络、会话、存储空间和内容权限", null));
                    }
                });
                return;
            default:
                result.notImplemented();
        }
    }

    private void cancel(String key) {
        cancelled = key;
        if (key != null && key.equals(active)) {
            new Thread(() -> engine.destroyProcessById(key)).start();
        }
    }

    @Override public void onDestroy() {
        closed = true;
        cancel(active);
        worker.shutdownNow();
        super.onDestroy();
    }

    private void checkCancelled(String key) throws InterruptedException {
        if (closed || key.equals(cancelled)) throw new InterruptedException();
    }

    private Object runMedia(MethodCall call) throws Exception {
        String key = call.argument("key");
        if (key == null || !key.matches("[0-9]+")) throw new IllegalArgumentException();
        active = key;
        File root = new File(getCacheDir(), "vault-work");
        File dir = new File(root, key);
        try {
            checkCancelled(key);
            engine.init(getApplicationContext());
            FFmpeg.getInstance().init(getApplicationContext());
            if (!dir.mkdirs()) throw new IOException();
            YoutubeDLRequest request = new YoutubeDLRequest((String) call.argument("url"));
            request.addOption("--ignore-config").addOption("--socket-timeout", 20);
            String cookies = call.argument("cookies");
            if (cookies != null && !cookies.isEmpty()) {
                File jar = new File(dir, "cookies.txt");
                try (FileWriter writer = new FileWriter(jar)) {
                    writer.write(cookies);
                }
                request.addOption("--cookies", jar.getAbsolutePath());
            }
            checkCancelled(key);
            boolean playlists = call.method.equals("playlists");
            if (playlists || call.method.equals("load")) {
                request.addOption("--flat-playlist").addOption("--dump-json")
                        .addOption("--ignore-errors").addOption("--playlist-end", 5000);
                String output = engine.execute(request, key, (percent, eta, line) -> Unit.INSTANCE).getOut();
                List<Map<String,String>> items = new ArrayList<>();
                for (String line : output.split("\n")) {
                    if (!line.startsWith("{")) continue;
                    JSONObject entry = new JSONObject(line);
                    String id = entry.optString("id");
                    if (!id.matches(playlists ? "[a-zA-Z0-9_-]{2,100}" : "[a-zA-Z0-9_-]{11}")) continue;
                    Map<String,String> item = new HashMap<>();
                    item.put("id", id);
                    item.put("title", entry.optString("title", id));
                    item.put("artist", entry.optString("artist", entry.optString("uploader", "")));
                    items.add(item);
                }
                if (items.isEmpty()) throw new IOException();
                return items;
            }
            String format = call.argument("format");
            request.addOption("--no-playlist").addOption("--embed-metadata")
                    .addOption("--newline").addOption("--progress")
                    .addOption("-o", new File(dir, "media.%(ext)s").getAbsolutePath());
            if ("mkv".equals(format)) {
                request.addOption("-f", "bv*+ba/b").addOption("--merge-output-format", "mkv")
                        .addOption("--remux-video", "mkv");
            } else if ("flac".equals(format) || "mp3".equals(format)) {
                request.addOption("-f", "ba/b").addOption("-x")
                        .addOption("--audio-format", format).addOption("--audio-quality", "0");
            } else {
                throw new IllegalArgumentException();
            }
            engine.execute(request, key, (percent, eta, line) -> {
                if (percent >= 0 && !closed) {
                    runOnUiThread(() -> channel.invokeMethod("progress",
                            Arrays.asList(key, percent.doubleValue())));
                }
                return Unit.INSTANCE;
            });
            checkCancelled(key);
            File media = new File(dir, "media." + format);
            if (media.length() == 0) throw new IOException();
            return publish(media, call.argument("name"), format, key);
        } finally {
            active = null;
            clearWork(dir);
        }
    }

    private static void clearWork(File dir) {
        File[] files = dir.listFiles();
        if (files != null) for (File file : files) file.delete();
        dir.delete();
    }

    private String publish(File file, String name, String format, String key) throws Exception {
        ContentValues values = new ContentValues();
        values.put(DISPLAY_NAME, name + "." + format);
        values.put(MIME_TYPE, format.equals("mkv") ? "video/x-matroska" :
                format.equals("mp3") ? "audio/mpeg" : "audio/flac");
        values.put(RELATIVE_PATH, DIRECTORY);
        values.put(IS_PENDING, 1);
        Uri uri = getContentResolver().insert(DOWNLOADS, values);
        if (uri == null) throw new IOException();
        try {
            try (OutputStream stream = getContentResolver().openOutputStream(uri)) {
                if (stream == null) throw new IOException();
                Files.copy(file.toPath(), stream);
            }
            checkCancelled(key);
            values.clear();
            values.put(IS_PENDING, 0);
            if (getContentResolver().update(uri, values, null, null) != 1) throw new IOException();
            return uri.toString();
        } catch (Exception e) {
            getContentResolver().delete(uri, null, null);
            throw e;
        }
    }

    private List<Map<String,String>> history() {
        List<Map<String,String>> files = new ArrayList<>();
        try (Cursor rows = getContentResolver().query(DOWNLOADS, new String[]{_ID, DISPLAY_NAME},
                RELATIVE_PATH + "=? AND " + IS_PENDING + "=0", new String[]{DIRECTORY}, DATE_ADDED + " DESC")) {
            while (rows != null && rows.moveToNext()) {
                Map<String,String> file = new HashMap<>();
                file.put("name", rows.getString(1));
                file.put("uri", ContentUris.withAppendedId(DOWNLOADS, rows.getLong(0)).toString());
                files.add(file);
            }
        }
        return files;
    }
}
