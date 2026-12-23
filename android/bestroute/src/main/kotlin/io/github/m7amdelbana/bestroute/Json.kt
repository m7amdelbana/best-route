package io.github.m7amdelbana.bestroute

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal fun jsonOrNull(text: String): JSONObject? = try {
    JSONObject(text)
} catch (error: JSONException) {
    null
}

internal fun parseJson(text: String, failure: String): JSONObject =
    jsonOrNull(text) ?: throw RouteException.InvalidResponse(failure)

internal fun JSONObject.string(key: String): String? = opt(key) as? String

internal fun JSONObject.int(key: String): Int? = (opt(key) as? Number)?.toInt()

internal fun JSONObject.double(key: String): Double? = (opt(key) as? Number)?.toDouble()

internal fun JSONObject.boolean(key: String): Boolean? = opt(key) as? Boolean

internal fun JSONObject.objects(key: String): List<JSONObject> = optJSONArray(key).items().filterIsInstance<JSONObject>()

internal fun JSONObject.strings(key: String): List<String> = optJSONArray(key).items().filterIsInstance<String>()

internal fun JSONObject.ints(key: String): List<Int> = optJSONArray(key).items().mapNotNull { (it as? Number)?.toInt() }

internal fun JSONArray?.items(): List<Any?> = if (this == null) emptyList() else List(length()) { opt(it) }
