package com.diamon.aster.terminal;

import android.content.Context;
import android.graphics.Typeface;
import android.text.InputType;
import android.view.KeyEvent;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.function.Consumer;

/** Consola derivada de la vista de terminal de CalculoCivil. */
public final class PythonTerminalView extends LinearLayout {
    private final ScrollView scroll;
    private final TextView log;
    private final EditText input;
    private final StringBuilder pending = new StringBuilder();
    private static final int MAX = 65536;
    private boolean scheduled;
    public Consumer<String> command;

    public PythonTerminalView(Context context) {
        super(context);
        setOrientation(VERTICAL);
        int dp = (int) (10 * getResources().getDisplayMetrics().density);
        setPadding(dp, dp, dp, 0);
        setBackgroundColor(0xff06121d);
        scroll = new ScrollView(context);
        log = new TextView(context);
        log.setTextColor(0xffc9e5ee);
        log.setTypeface(Typeface.MONOSPACE);
        log.setTextSize(14);
        log.setTextIsSelectable(true);
        scroll.addView(log);
        addView(scroll, new LayoutParams(-1, 0, 1));
        input = new EditText(context);
        input.setTextColor(0xff55efd7);
        input.setHintTextColor(0xff82a5b6);
        input.setHint(">>>  print(6 * 7)");
        input.setSingleLine(true);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS |
                InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD);
        input.setImeOptions(EditorInfo.IME_ACTION_SEND | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        input.setTypeface(Typeface.MONOSPACE);
        input.setTextSize(15);
        input.setOnEditorActionListener((view, id, event) -> {
            if (id != EditorInfo.IME_ACTION_SEND &&
                    (event == null || event.getKeyCode() != KeyEvent.KEYCODE_ENTER)) return false;
            if (event == null || event.getAction() == KeyEvent.ACTION_DOWN) {
                String line = input.getText().toString();
                input.setText("");
                append(">>> " + line + "\n");
                if (command != null) command.accept(line);
            }
            return true;
        });
        addView(input, new LayoutParams(-1, -2));
    }

    public synchronized void append(String text) {
        pending.append(text);
        if (pending.length() > MAX) pending.delete(0, pending.length() - MAX);
        if (!scheduled) {
            scheduled = true;
            postDelayed(this::flushOutput, 40);
        }
    }

    private synchronized void flushOutput() {
        if (log.length() + pending.length() > MAX) {
            int keep = Math.min(log.length(), (MAX - pending.length()) / 2);
            log.setText(log.getText().subSequence(log.length() - keep, log.length()));
        }
        log.append(pending.toString());
        pending.setLength(0);
        scheduled = false;
        scroll.post(() -> scroll.fullScroll(FOCUS_DOWN));
    }
}
