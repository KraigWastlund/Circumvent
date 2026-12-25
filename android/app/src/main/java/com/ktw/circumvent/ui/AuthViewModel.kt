package com.ktw.circumvent.ui

import android.app.Activity
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.google.firebase.auth.PhoneAuthProvider
import com.ktw.circumvent.auth.PhoneAuthClient
import com.ktw.circumvent.auth.PhoneAuthErrorMessage
import com.ktw.circumvent.util.PhoneNumberNormalizer
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class AuthUiState(
    val phoneInput: String = "",
    val code: String = "",
    val verificationId: String? = null,
    val pendingPhone: String? = null,
    val isWorking: Boolean = false,
    val error: String? = null,
    val info: String? = null,
)

class AuthViewModel(
    private val client: PhoneAuthClient = PhoneAuthClient(),
) : ViewModel() {
    private val _state = MutableStateFlow(AuthUiState())
    val state: StateFlow<AuthUiState> = _state.asStateFlow()
    private var resendToken: PhoneAuthProvider.ForceResendingToken? = null

    fun onPhoneChanged(value: String) {
        val formatted = if (value.startsWith("+")) value else PhoneNumberNormalizer.formatForDisplay(value)
        _state.update { it.copy(phoneInput = formatted, error = null) }
    }

    fun onCodeChanged(value: String) {
        _state.update { it.copy(code = value.filter { ch -> ch.isDigit() }.take(6), error = null) }
    }

    fun sendCode(activity: Activity, resend: Boolean = false) {
        viewModelScope.launch {
            _state.update { it.copy(isWorking = true, error = null, info = null) }
            runCatching {
                client.sendCode(activity, _state.value.phoneInput, if (resend) resendToken else null)
            }.onSuccess { result ->
                resendToken = result.resendToken
                if (result.verificationId.isBlank()) {
                    startOver()
                } else {
                    _state.update {
                        it.copy(
                            isWorking = false,
                            verificationId = result.verificationId,
                            pendingPhone = result.e164,
                            info = "A verification code is on the way.",
                        )
                    }
                }
            }.onFailure { error ->
                _state.update { it.copy(isWorking = false, error = PhoneAuthErrorMessage.forSendingCode(error)) }
            }
        }
    }

    fun verify() {
        val verificationId = _state.value.verificationId
        viewModelScope.launch {
            _state.update { it.copy(isWorking = true, error = null, info = null) }
            runCatching { client.verify(verificationId.orEmpty(), _state.value.code) }
                .onFailure { error ->
                    _state.update { it.copy(isWorking = false, error = PhoneAuthErrorMessage.forVerifyingCode(error)) }
                }
                .onSuccess { startOver() }
        }
    }

    /** Signed in. The next sign-in, after signing out or deleting the account, starts with the number again. */
    private fun startOver() {
        resendToken = null
        _state.value = AuthUiState()
    }

    fun backToPhone() {
        _state.update {
            it.copy(verificationId = null, code = "", error = null, info = null, pendingPhone = null)
        }
    }
}
