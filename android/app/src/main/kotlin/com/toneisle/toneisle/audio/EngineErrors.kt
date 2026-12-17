package com.toneisle.toneisle.audio

/** 与 docs/PRD.md §8.3 对齐的错误码；Dart 层负责映射为中文提示。 */
object EngineErrors {
    const val E_UNSUPPORTED_CODEC = "E_UNSUPPORTED_CODEC"
    const val E_CORRUPT_FILE = "E_CORRUPT_FILE"
    const val E_URI_PERMISSION = "E_URI_PERMISSION"
    const val E_NO_SPACE = "E_NO_SPACE"
    const val E_ENCODE_FAILED = "E_ENCODE_FAILED"
    const val E_CANCELLED = "E_CANCELLED"
    const val E_UNKNOWN = "E_UNKNOWN"

    fun fromLog(log: String?): String {
        val text = log?.lowercase() ?: return E_UNKNOWN
        return when {
            "no space left" in text || "enospc" in text -> E_NO_SPACE
            "permission denied" in text || "invalid argument" in text -> E_URI_PERMISSION
            "unknown encoder" in text || "unsupported codec" in text -> E_UNSUPPORTED_CODEC
            "invalid data" in text || "could not" in text || "no such file" in text -> E_CORRUPT_FILE
            else -> E_ENCODE_FAILED
        }
    }
}
