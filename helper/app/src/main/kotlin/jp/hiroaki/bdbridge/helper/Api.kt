package jp.hiroaki.bdbridge.helper

import org.json.JSONArray
import org.json.JSONObject

/**
 * What the routes ask of the television the helper runs on, beside the copies and the registered phones: the
 * helper's version, whether the guide may be read and the tuner is there, its clock, and the room left. Asked anew
 * each time. On the television it is the platform's (Helper.television); a test gives answers of its own.
 */
interface Television {
    val helperVersion: String
    fun hasListingsPermission(): Boolean
    fun tunerInstalled(): Boolean
    fun now(): Long
    fun timeZone(): String
    fun bootedAt(): Long
    fun startedAt(): Long?
    fun freeSpace(): Long
}

/**
 * The helper's HTTP API. `/ping` and `POST /v1/pair` need no token; everything else needs
 * `Authorization: Bearer <token>` from a registration made on the TV screen.
 */
class Api(private val snapshots: Snapshots, private val devices: Devices, private val television: Television) {
    fun handle(req: Request): Response {
        if (req.method != "GET" && req.method != "HEAD" && req.method != "POST") return Response.error(405, "methodNotAllowed")
        return when {
            req.path == "/ping" -> ping()
            req.path == "/v1/pair" -> if (req.method == "POST") pair(req) else Response.error(405, "methodNotAllowed")
            req.path.startsWith("/v1/") -> {
                authenticate(req) ?: return Response.error(401, "unauthorized")
                when {
                    req.path == "/v1/info" -> info()
                    req.path == "/v1/channels" -> cached(req, snapshots.channels())
                    req.path.startsWith("/v1/guide/") -> guide(req, req.path.removePrefix("/v1/guide/"))
                    req.path.startsWith("/v1/logos/") -> logos(req, req.path.removePrefix("/v1/logos/"))
                    else -> Response.error(404, "notFound")
                }
            }
            else -> Response.error(404, "notFound")
        }
    }

    private fun ping(): Response = Response.json(200, JSONObject()
        .put("app", "recbridge-helper").put("api", JSONArray().put(VERSION)).put("version", television.helperVersion))

    private fun pair(req: Request): Response {
        val body = try { JSONObject(String(req.body, Charsets.UTF_8)) } catch (e: Exception) { return Response.error(400, "badRequest") }
        val code = body.optString("code")
        val label = body.optString("label")
        // Six ASCII digits, as the code is shown (Devices.showCode): digits of another kind, which Char.isDigit takes,
        // could never be the code, and are not counted as a wrong one.
        if (code.length != 6 || !code.all { it in '0'..'9' }) return Response.error(400, "badRequest")
        return when (val result = devices.redeem(code, label, television.now())) {
            is Pairing.Granted -> Response.json(200, JSONObject().put("token", result.token).put("deviceId", result.device.id)
                .put("api", JSONArray().put(VERSION)).put("version", television.helperVersion))
            Pairing.NoCode -> Response.error(403, "noCode")
            Pairing.BadCode -> Response.error(403, "badCode")
            Pairing.Locked -> Response.error(429, "locked", mapOf("Retry-After" to (Devices.LOCK_MS / 1000).toString()))
            // The answer to anything else that fails inside the helper (HttpServer); the code still holds.
            Pairing.NotKept -> Response.error(500, "internal")
        }
    }

    private fun authenticate(req: Request): Device? {
        val value = req.header("authorization") ?: return null
        if (!value.startsWith("Bearer ", ignoreCase = true)) return null
        return devices.authenticate(value.substring(7).trim(), television.now())
    }

    private fun info(): Response {
        val types = JSONObject()
        for ((bt, s) in snapshots.typeStates()) types.put(bt, s.toJson())
        val o = JSONObject()
            .put("helperVersion", television.helperVersion)
            .put("api", JSONArray().put(VERSION))
            .put("features", JSONArray())
            .put("listingsPermission", television.hasListingsPermission())
            .put("tunerInstalled", television.tunerInstalled())
            .put("now", television.now())
            .put("timeZone", television.timeZone())
            .put("bootedAt", television.bootedAt())
            .put("startedAt", television.startedAt() ?: JSONObject.NULL)
            .put("building", snapshots.building)
            .put("lastBuildMs", snapshots.lastBuildMs ?: JSONObject.NULL)
            .put("lastBuildError", snapshots.lastBuildError ?: JSONObject.NULL)
            .put("tunerLastWrite", snapshots.tunerLastWrite ?: JSONObject.NULL)
            .put("storeRows", snapshots.storeRows?.toJson() ?: JSONObject.NULL)
            .put("freeSpace", television.freeSpace())
            .put("types", types)
        return Response.json(200, o)
    }

    private fun guide(req: Request, bt: String): Response {
        if (bt !in Tuner.TYPES) return Response.error(404, "noSuchType")
        if (!snapshots.hasAnyCopy) return notReady()
        val (gz, etag) = snapshots.guide(bt) ?: return Response.error(404, "noSuchType")
        if (req.header("if-none-match") == etag) return Response.notModified(etag)
        return if (req.accepts("gzip")) Response(200, gz, headers = mapOf("ETag" to etag), encoding = "gzip")
        else Response(200, snapshots.inflate(gz), headers = mapOf("ETag" to etag))
    }

    private fun logos(req: Request, bt: String): Response {
        if (bt !in Tuner.TYPES) return Response.error(404, "noSuchType")
        if (!snapshots.hasAnyCopy) return notReady()
        return cached(req, snapshots.logos(bt) ?: return Response.error(404, "noSuchType"))
    }

    private fun cached(req: Request, found: Pair<ByteArray, String>?): Response {
        if (!snapshots.hasAnyCopy) return notReady()
        val (body, etag) = found ?: return Response.error(404, "notFound")
        if (req.header("if-none-match") == etag) return Response.notModified(etag)
        return Response(200, body, headers = mapOf("ETag" to etag))
    }

    private fun notReady(): Response {
        val reason = when {
            !television.hasListingsPermission() -> "noPermission"
            !television.tunerInstalled() -> "noTuner"
            else -> "building"
        }
        return Response.error(503, reason, mapOf("Retry-After" to "60"))
    }

    companion object {
        /** The API's version: what `api` says in /ping, a pairing's answer and /v1/info. */
        const val VERSION = 1
    }
}
