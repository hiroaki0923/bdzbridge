package jp.hiroaki.bdbridge.helper

import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.net.ConnectException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.Collections
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import kotlin.random.Random

/** The helper's HTTP server (HttpServer), over a socket on the loopback. */
class HttpTest {
    private val loopback = InetAddress.getLoopbackAddress()
    private val warned: MutableList<String> = Collections.synchronizedList(ArrayList())
    private val handled: MutableList<Request> = Collections.synchronizedList(ArrayList())
    @Volatile private var answer: (Request) -> Response = { Response(200, "{}".toByteArray()) }
    private var port = 0
    private lateinit var server: HttpServer

    /** What came back: the status line, the headers by their names in lower case, and the body. */
    private class Answer(val statusLine: String, val head: String, val headers: Map<String, String>, val body: ByteArray) {
        val status get() = statusLine.split(' ')[1].toInt()
        fun header(name: String) = headers[name.lowercase()]
    }

    @Before
    fun start() {
        port = ServerSocket(0, 50, loopback).use { it.localPort }
        server = HttpServer(port, { warned.add(it) }, loopback) { handled.add(it); answer(it) }
        server.start()
    }

    @After
    fun stop() = server.stop()

    /** The server listens on a thread of its own, so the first connection may come before it does. */
    private fun connect(): Socket {
        val until = System.nanoTime() + 5_000_000_000L
        while (true) {
            try {
                return Socket(loopback, port)
            } catch (e: ConnectException) {
                if (System.nanoTime() > until) throw e
                Thread.sleep(10)
            }
        }
    }

    /**
     * Sends the bytes as they are, closing the sending side after them where asked, and reads the answer to the end
     * the server's close makes. Each test sends only what the server reads, so that its close is never a reset.
     */
    private fun send(raw: ByteArray, thenClose: Boolean = false): Answer = connect().use { s ->
        s.soTimeout = 5000
        s.getOutputStream().write(raw)
        s.getOutputStream().flush()
        if (thenClose) s.shutdownOutput()
        val all = s.getInputStream().readBytes()
        val end = (0..all.size - 4).first { all[it] == '\r'.code.toByte() && String(all, it, 4, Charsets.ISO_8859_1) == "\r\n\r\n" }
        val head = String(all, 0, end + 4, Charsets.ISO_8859_1)
        val lines = head.removeSuffix("\r\n\r\n").split("\r\n")
        val headers = lines.drop(1).associate { it.substringBefore(": ").lowercase() to it.substringAfter(": ") }
        val answer = Answer(lines[0], head, headers, all.copyOfRange(end + 4, all.size))
        // Every answer says that the connection ends with it, as it does.
        assertEquals("close", answer.header("Connection"))
        answer
    }

    private fun send(text: String, thenClose: Boolean = false) = send(text.toByteArray(Charsets.ISO_8859_1), thenClose)

    private fun get(path: String, vararg headers: String) =
        send("GET $path HTTP/1.1\r\n" + headers.joinToString("") { "$it\r\n" } + "\r\n")

    private fun gzip(bytes: ByteArray): ByteArray =
        ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(bytes) } }.toByteArray()

    private fun gunzip(bytes: ByteArray): ByteArray = GZIPInputStream(bytes.inputStream()).use { it.readBytes() }

    private fun assertBadRequest(answer: Answer) {
        assertEquals(400, answer.status)
        assertJson("""{"error":"badRequest"}""", answer.body)
        assertTrue("handed on: ${handled.map { it.path }}", handled.isEmpty())
    }

    @Test
    fun aRequestIsItsMethodItsPathWithoutTheQueryItsHeadersInAnyCaseAndItsBodyByItsLength() {
        val answer = send("POST /v1/pair?code=1&x=2 HTTP/1.1\r\nHost: tv\r\nX-Mixed-Case:  a: b \r\nContent-Length: 11\r\n\r\nhello world")
        assertEquals(200, answer.status)
        val request = handled.single()
        assertEquals("POST", request.method)
        assertEquals("/v1/pair", request.path)
        assertEquals(setOf("host", "x-mixed-case", "content-length"), request.headers.keys)
        assertEquals("a: b", request.header("X-MIXED-CASE"))
        assertEquals("a: b", request.header("x-mixed-case"))
        assertEquals("tv", request.header("Host"))
        assertEquals("hello world", String(request.body))
    }

    @Test
    fun aRequestWithNoLengthHasNoBody() {
        get("/ping")
        assertEquals(0, handled.single().body.size)
    }

    @Test
    fun theHeadIsTheStatusTheTypeTheLengthNoCacheAndCloseThenTheAnswersOwnHeaders() {
        // Retry-After is the one a route gives; a second shows that each is written, in its order.
        answer = { Response(200, "{}".toByteArray(), headers = mapOf("Retry-After" to "60", "X-Second" to "2")) }
        val sent = get("/ping")
        assertEquals("HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: 2\r\n" +
            "Cache-Control: no-cache\r\nConnection: close\r\nRetry-After: 60\r\nX-Second: 2\r\n\r\n", sent.head)
        assertEquals("{}", String(sent.body))
    }

    @Test
    fun eachStatusTheRoutesGiveHasItsReason() {
        val reasons = mapOf(200 to "OK", 400 to "Bad Request", 401 to "Unauthorized",
            403 to "Forbidden", 404 to "Not Found", 405 to "Method Not Allowed", 429 to "Too Many Requests",
            500 to "Internal Server Error", 503 to "Service Unavailable", 418 to "Status")
        for ((status, reason) in reasons) {
            answer = { Response(status) }
            assertEquals("HTTP/1.1 $status $reason", get("/ping").statusLine)
        }
    }

    @Test
    fun headSendsTheHeadAloneWithTheLengthOfTheBody() {
        answer = { Response(200, ByteArray(2000) { 'a'.code.toByte() }) }
        val plain = send("HEAD /v1/info HTTP/1.1\r\n\r\n")
        assertEquals("2000", plain.header("Content-Length"))
        assertEquals(0, plain.body.size)
        val zipped = send("HEAD /v1/info HTTP/1.1\r\nAccept-Encoding: gzip\r\n\r\n")
        assertEquals("gzip", zipped.header("Content-Encoding"))
        assertEquals(gzip(ByteArray(2000) { 'a'.code.toByte() }).size.toString(), zipped.header("Content-Length"))
        assertEquals(0, zipped.body.size)
    }

    @Test
    fun anAnswerOf1KBOrMoreIsGzippedForAClientThatAcceptsGzip() {
        val body = ByteArray(1024) { 'a'.code.toByte() }
        answer = { Response(200, body) }
        for (accept in listOf("gzip", "deflate, gzip;q=1.0", "GZIP-NOT, gzip ", "br,gzip")) {
            val zipped = get("/v1/info", "accept-encoding: $accept")
            assertEquals(accept, "gzip", zipped.header("Content-Encoding"))
            assertEquals(accept, "Accept-Encoding", zipped.header("Vary"))
            assertEquals(zipped.body.size.toString(), zipped.header("Content-Length"))
            assertArrayEquals(accept, body, gunzip(zipped.body))
        }
    }

    @Test
    fun anAnswerUnder1KBOrForAClientThatDoesNotAcceptGzipIsSentAsItIs() {
        val small = ByteArray(1023) { 'a'.code.toByte() }
        answer = { Response(200, small) }
        val unzipped = get("/v1/info", "Accept-Encoding: gzip")
        assertNull(unzipped.header("Content-Encoding"))
        assertNull(unzipped.header("Vary"))
        assertArrayEquals(small, unzipped.body)
        val large = ByteArray(5000) { 'a'.code.toByte() }
        answer = { Response(200, large) }
        for (accept in listOf(null, "deflate", "br, x-gzip", "gzip2")) {
            val sent = if (accept == null) get("/v1/info") else get("/v1/info", "Accept-Encoding: $accept")
            assertNull("$accept", sent.header("Content-Encoding"))
            assertArrayEquals("$accept", large, sent.body)
        }
    }

    @Test
    fun anAnswerAlreadyCompressedIsSentAsItIs() {
        val compressed = gzip(Random(1).nextBytes(4000))
        assertTrue(compressed.size >= 1024)
        answer = { Response(200, compressed, encoding = "gzip") }
        for (sent in listOf(get("/v1/guide/td", "Accept-Encoding: gzip"), get("/v1/guide/td"))) {
            assertEquals("gzip", sent.header("Content-Encoding"))
            assertEquals("Accept-Encoding", sent.header("Vary"))
            assertEquals(compressed.size.toString(), sent.header("Content-Length"))
            assertArrayEquals(compressed, sent.body)
            assertEquals(1, Regex("Content-Encoding").findAll(sent.head).count())
        }
    }

    @Test
    fun headersOf16KBAreReadAndHeadersOverIt400() {
        // The request line and the header lines are counted together, their line ends apart.
        val line = "GET / HTTP/1.1"
        fun header(name: Char, length: Int) = "X-$name: " + "v".repeat(length - 5)
        val fits = listOf(header('A', 8000), header('B', 8000), header('C', 16_384 - line.length - 16_000))
        assertEquals(200, send(line + "\r\n" + fits.joinToString("") { "$it\r\n" } + "\r\n").status)
        handled.clear()
        val over = listOf(header('A', 8000), header('B', 8000), header('C', 16_385 - line.length - 16_000))
        // Read up to the line that is over, and no further.
        assertBadRequest(send(line + "\r\n" + over.joinToString("") { "$it\r\n" }))
    }

    @Test
    fun aBodyOf64KBIsReadAndOneOverIt400() {
        val body = "b".repeat(65_536)
        assertEquals(200, send("POST /v1/pair HTTP/1.1\r\nContent-Length: 65536\r\n\r\n$body").status)
        assertEquals(65_536, handled.single().body.size)
        handled.clear()
        assertBadRequest(send("POST /v1/pair HTTP/1.1\r\nContent-Length: 65537\r\n\r\n"))
        assertBadRequest(send("POST /v1/pair HTTP/1.1\r\nContent-Length: -1\r\n\r\n"))
    }

    @Test
    fun aLineOf8KBIsReadAndOneOverIt400() {
        val line = "GET /" + "p".repeat(8192 - "GET / HTTP/1.1".length) + " HTTP/1.1"
        assertEquals(8192, line.length)
        assertEquals(200, send("$line\r\n\r\n").status)
        assertEquals(8192 - "GET / HTTP/1.1".length + 1, handled.single().path.length)
        handled.clear()
        // The 8,193rd byte of a line ends the read.
        assertBadRequest(send(("$line ").substring(0, 8193)))
    }

    @Test
    fun aRequestLineWithNoPathIs400() {
        assertBadRequest(send("GET\r\n"))
    }

    @Test
    fun aConnectionClosedBeforeTheRequestIsWholeIs400() {
        assertBadRequest(send("", thenClose = true))
        assertBadRequest(send("GET /ping HTTP/1.1\r\nHost: tv\r\n", thenClose = true))
        assertBadRequest(send("POST /v1/pair HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc", thenClose = true))
    }

    @Test
    fun aHandlerThatThrowsIs500InternalAndIsWarnedOf() {
        answer = { throw IllegalStateException("boom") }
        val sent = get("/v1/info")
        assertEquals(500, sent.status)
        assertJson("""{"error":"internal"}""", sent.body)
        assertEquals(listOf("handle /v1/info: java.lang.IllegalStateException: boom"), warned.toList())
    }
}
