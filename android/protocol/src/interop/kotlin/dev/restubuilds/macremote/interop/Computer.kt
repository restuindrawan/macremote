package dev.restubuilds.macremote.interop

import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

enum class Kind(val label: String, val computerName: String) {
    /** tools/interop-computer, made of the released Swift code. */
    MAC("Mac", "Stand-in Mac"),

    /** windows/companion/examples/pretend.rs, the Windows companion without Windows. */
    PC("PC", "Stand-in PC"),
}

/** A computer that runs as a program of its own and tells every action in a line. */
class Computer(val kind: Kind, program: File, approvalSeconds: Int = 120) : AutoCloseable {
    val name = kind.computerName
    lateinit var id: String
        private set
    var port = 0
        private set

    private val process = ProcessBuilder(
        program.path, "--port", "0", "--name", name, "--approval-seconds", "$approvalSeconds",
    ).redirectError(ProcessBuilder.Redirect.INHERIT).start()
    private val instructions = process.outputStream.bufferedWriter()

    /** Lines that nobody has looked at yet, by what they are about. */
    private val lines = ConcurrentHashMap<String, Channel<String>>()

    /** Every line, to explain a failure. */
    val said: MutableCollection<String> = ConcurrentLinkedQueue()

    init {
        running += process
        thread(isDaemon = true) {
            process.inputStream.bufferedReader().forEachLine { line ->
                said += line
                val (topic, text) = sort(line)
                queue(topic).trySend(text)
            }
        }
    }

    suspend fun start(): Computer {
        id = next("id")
        port = next("ready").toInt()
        return this
    }

    /** The next line about this, without the topic. */
    suspend fun next(topic: String, limit: Duration = 8.seconds): String =
        withTimeoutOrNull(limit) { queue(topic).receive() } ?: fail("the computer didn’t say “$topic”")

    /** The next thing a phone's command did. */
    suspend fun nextAction() = next(ACTION)

    /** What the stand-in Mac heard while signing in or pairing, since the last call. */
    suspend fun heard(): List<String> {
        // Changes nothing, but its answer comes after all the lines from before.
        tell("talk")
        return rest("heard")
    }

    /** Everything about this that nobody has looked at. */
    fun rest(topic: String): List<String> = generateSequence { queue(topic).tryReceive().getOrNull() }.toList()

    /** Checks that phones did nothing else, some time after the last command. */
    suspend fun expectNoAction() {
        delay(300.milliseconds)
        expect("commands nobody expected", rest(ACTION), emptyList<String>())
    }

    /** Follows an instruction, or answers the question on the computer's screen. */
    suspend fun tell(instruction: String) {
        instructions.write("$instruction\n")
        instructions.flush()
        when (kind) {
            Kind.MAC -> expect("the computer followed", next("done"), instruction)
            // Doesn't say when it's done.
            Kind.PC -> delay(300.milliseconds)
        }
    }

    override fun close() {
        // Without instructions it quits.
        try {
            instructions.close()
        } catch (_: IOException) {
            // It has quit already.
        }
        if (!process.waitFor(3, TimeUnit.SECONDS)) process.destroyForcibly()
        running -= process
    }

    private fun queue(topic: String) = lines.computeIfAbsent(topic) { Channel(Channel.UNLIMITED) }

    private fun sort(line: String): Pair<String, String> {
        val topic = line.substringBefore(' ')
        return when {
            line == "pair over" -> "pair over" to ""
            topic == "command" -> ACTION to line.substringAfter(' ')
            topic in listOf("input", "volume", "muted") -> ACTION to line
            // Something the phone should never have sent.
            topic in listOf("refused", "repeated") -> ACTION to line
            else -> topic to line.substringAfter(' ', "")
        }
    }

    companion object {
        const val ACTION = "action"

        private val running: MutableSet<Process> = ConcurrentHashMap.newKeySet()

        init {
            Runtime.getRuntime().addShutdownHook(thread(start = false) { running.forEach { it.destroyForcibly() } })
        }
    }
}
