package io.bolin.trackpadusb;

import java.util.List;

final class Mandarin {
    private Mandarin() {}

    // Preserve the exact identifier advertised by the device. Never silently
    // switch to an unrelated language or a network recognizer.
    static String select(List<String> languages) {
        for (String tag : new String[]{"zh-CN", "cmn-Hans-CN", "zh-Hans-CN", "cmn-CN", "zh-Hans", "zh"}) {
            for (String candidate : languages) {
                if (tag.equalsIgnoreCase(candidate.replace('_', '-'))) return candidate;
            }
        }
        return null;
    }
}
