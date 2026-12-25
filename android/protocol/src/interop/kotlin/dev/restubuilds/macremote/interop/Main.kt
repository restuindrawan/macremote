package dev.restubuilds.macremote.interop

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.util.concurrent.Executors
import kotlin.system.exitProcess
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource

// Runs the connection code of the Android app against computers that only tell what they
// would do. tools/interop-computer/run.sh starts it:
//
//     ./gradlew :protocol:interop -Pmac=<stand-in Mac> -Ppc=<pretend Windows companion>

class TestFailure(message: String) : Exception(message)

fun fail(message: String): Nothing = throw TestFailure(message)

fun expect(what: String, actual: Any?, expected: Any?) {
    if (actual != expected) fail("$what: “$actual” instead of “$expected”")
}

fun main(arguments: Array<String>) {
    val scenarios = arguments.flatMap { argument ->
        val (kind, program) = argument.split('=', limit = 2)
        Scenarios(Kind.valueOf(kind.uppercase()), File(program)).all
    }
    if (scenarios.isEmpty()) {
        println("Nothing to run: no computer given.")
        exitProcess(2)
    }
    // Side by side, because some of them wait for the phone's time limits. Each has its own
    // computer and its own thread, as the app has its main thread.
    val failures = runBlocking {
        scenarios.map { scenario -> async { run(scenario) } }.awaitAll().count { worked -> !worked }
    }
    println(if (failures == 0) "All ${scenarios.size} worked." else "$failures of ${scenarios.size} failed.")
    exitProcess(if (failures == 0) 0 else 1)
}

private suspend fun run(scenario: Scenario): Boolean {
    val start = TimeSource.Monotonic.markNow()
    val thread = Executors.newSingleThreadExecutor { Thread(it).apply { isDaemon = true } }.asCoroutineDispatcher()
    val problem = try {
        withContext(thread) {
            withTimeoutOrNull(60.seconds) { scenario.run(); "" } ?: "takes too long"
        }
    } catch (stopped: CancellationException) {
        throw stopped
    } catch (failure: TestFailure) {
        failure.message
    } catch (error: Throwable) {
        // Also TODO() and other errors, so that the rest still runs.
        error.stackTraceToString()
    } finally {
        thread.close()
    }
    val time = "%.1f s".format(start.elapsedNow().inWholeMilliseconds / 1000.0)
    println(if (problem == "") "✓ ${scenario.name} ($time)" else "✗ ${scenario.name} ($time): $problem")
    return problem == ""
}
