package it.benitomatteobercini.moliseis

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val mutationCompileError: Int = "PR77_KOTLIN_MUTATION"
    private var consentChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        consentChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "it.benitomatteobercini.moliseis/diagnostics_consent",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "decide" -> {
                        val storedOn = call.arguments as? Boolean
                        if (storedOn == null) {
                            result.error("invalid_consent", "Expected stored consent as a Boolean", null)
                        } else {
                            result.success(DiagnosticsConsentLatch.decide(storedOn))
                        }
                    }
                    "retire" -> {
                        DiagnosticsConsentLatch.retire()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        consentChannel?.setMethodCallHandler(null)
        consentChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}

// MethodChannel handlers run on the platform thread.
private object DiagnosticsConsentLatch {
    private enum class State { UNDECIDED, AUTHORIZED, DENIED }

    private var state = State.UNDECIDED

    fun decide(storedOn: Boolean): Boolean {
        val allowed = storedOn && state != State.DENIED
        state = if (allowed) State.AUTHORIZED else State.DENIED
        return allowed
    }

    fun retire() {
        state = State.DENIED
    }
}
