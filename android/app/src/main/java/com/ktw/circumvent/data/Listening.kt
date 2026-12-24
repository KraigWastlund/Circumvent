package com.ktw.circumvent.data

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

/** What a Firestore listener reported. A listener that fails ends its flow with the error. */
sealed interface Reading<out T> {
    data class Value<T>(val value: T, val fromCache: Boolean) : Reading<T>

    /**
     * There is nothing usable, and that doesn't mean there is nothing: this phone has no copy and
     * the server hasn't answered, or the document can't be read.
     */
    data object Unresolved : Reading<Nothing>
}

/** An empty list from this phone's copy may only mean it was never loaded here. */
fun <T> listReading(list: List<T>, fromCache: Boolean): Reading<List<T>> =
    if (list.isEmpty() && fromCache) Reading.Unresolved else Reading.Value(list, fromCache)

/** Null only when the server says the document doesn't exist. */
fun <T : Any> documentReading(value: T?, exists: Boolean, fromCache: Boolean): Reading<T?> =
    if (value == null && (exists || fromCache)) Reading.Unresolved else Reading.Value(value, fromCache)

object Listening {
    const val OFFLINE_MESSAGE = "Check your internet connection."

    /** How long the server gets to answer before an unresolved reading counts as a problem. */
    const val UNRESOLVED_GRACE_MS = 3_000L

    /** 2, 4, 8, 16, then every 30 seconds. */
    fun retryDelayMs(attempt: Int): Long = minOf(2_000L shl attempt.coerceIn(0, 4), 30_000L)
}

/** The answer to [ask], which is asked again after a failure, waiting longer each time. */
suspend fun <T> keepAsking(onProblem: (String) -> Unit, ask: suspend () -> T): T {
    var attempt = 0
    while (true) {
        try {
            return ask()
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            onProblem(error.message ?: "Something went wrong.")
        }
        delay(Listening.retryDelayMs(attempt))
        attempt++
    }
}

/**
 * The values of a listener, without its failures. Firestore stops a listener after an error, so
 * it is attached again, waiting longer each time until the server answers.
 *
 * [onProblem] gets a message when reading fails, and null once the server has answered. Nothing is
 * emitted for a failure, so the collector keeps what it has.
 */
fun <T> Flow<Reading<T>>.keepListening(onProblem: (String?) -> Unit = {}): Flow<T> {
    val readings = this
    return channelFlow {
        var attempt = 0
        var hasValue = false
        var grace: Job? = null
        while (true) {
            try {
                readings.collect { reading ->
                    grace?.cancel()
                    when (reading) {
                        is Reading.Value -> {
                            hasValue = true
                            send(reading.value)
                            // A cached value can come just before the next error.
                            if (!reading.fromCache) {
                                attempt = 0
                                onProblem(null)
                            }
                        }
                        // With a value already, this is only the connection going away.
                        Reading.Unresolved -> if (!hasValue) grace = launch {
                            delay(Listening.UNRESOLVED_GRACE_MS)
                            onProblem(Listening.OFFLINE_MESSAGE)
                        }
                    }
                }
                return@channelFlow
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                grace?.cancel()
                onProblem(error.message ?: "Something went wrong.")
            }
            delay(Listening.retryDelayMs(attempt))
            attempt++
        }
    }.distinctUntilChanged()
}
