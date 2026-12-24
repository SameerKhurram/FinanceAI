package com.example.ai_finance_app;

import android.database.Cursor;
import android.net.Uri;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

public class MainActivity extends FlutterActivity {
  private static final String CHANNEL = "com.example.ai_finance_app/sms";

  @Override
  public void configureFlutterEngine(FlutterEngine flutterEngine) {
    super.configureFlutterEngine(flutterEngine);
    new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), CHANNEL)
        .setMethodCallHandler(
            (call, result) -> {
              if ("readInbox".equals(call.method)) {
                Integer maxCount = call.argument("maxCount");
                Long sinceMillis = call.argument("sinceMillis");
                try {
                  result.success(
                      readInbox(maxCount == null ? 200 : maxCount, sinceMillis));
                } catch (Exception exception) {
                  result.error("SMS_READ_FAILED", "Unable to read SMS messages.", null);
                }
              } else {
                result.notImplemented();
              }
            });
  }

  private List<Map<String, Object>> readInbox(int maxCount, Long sinceMillis) {
    List<Map<String, Object>> messages = new ArrayList<>();
    Uri uri = Uri.parse("content://sms/inbox");
    String selection = null;
    String[] selectionArgs = null;
    if (sinceMillis != null) {
      selection = "date >= ?";
      selectionArgs = new String[] {String.valueOf(sinceMillis)};
    }

    Cursor cursor =
        getContentResolver()
            .query(uri, new String[] {"address", "body", "date"}, selection, selectionArgs, "date DESC");
    if (cursor == null) {
      return messages;
    }

    try {
      int count = 0;
      while (cursor.moveToNext() && count < maxCount) {
        Map<String, Object> message = new HashMap<>();
        message.put("address", cursor.getString(0));
        message.put("body", cursor.getString(1));
        message.put("date", cursor.getLong(2));
        messages.add(message);
        count++;
      }
    } finally {
      cursor.close();
    }
    return messages;
  }
}
