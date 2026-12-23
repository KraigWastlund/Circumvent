package com.ktw.circumvent.ui

import android.app.Activity
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.ktw.circumvent.R
import com.ktw.circumvent.util.AppLinks
import com.ktw.circumvent.util.PhoneNumberNormalizer

@Composable
fun AuthGateScreen(
    viewModel: AuthViewModel = viewModel(),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val activity = LocalContext.current as Activity
    val awaitingCode = !state.verificationId.isNullOrBlank()

    Scaffold { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .consumeWindowInsets(innerPadding)
                // Fills the screen when it fits; scrolls on small phones, with large text or the keyboard up.
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.weight(1f))
            AppIcon()
            Spacer(Modifier.height(20.dp))
            Text(stringResource(R.string.app_name), style = MaterialTheme.typography.headlineLarge)
            Text(
                text = if (awaitingCode) {
                    "Enter the 6-digit code sent to ${PhoneNumberNormalizer.prettyE164(state.pendingPhone.orEmpty())}."
                } else {
                    "Sign in with your phone number. US numbers can be entered without +1."
                },
                style = MaterialTheme.typography.bodyLarge,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(top = 12.dp, bottom = 20.dp),
            )

            if (!awaitingCode) {
                OutlinedTextField(
                    value = state.phoneInput,
                    onValueChange = viewModel::onPhoneChanged,
                    label = { Text("Phone number") },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                )
                Spacer(Modifier.height(12.dp))
                Button(
                    onClick = { viewModel.sendCode(activity) },
                    enabled = !state.isWorking && PhoneNumberNormalizer.normalize(state.phoneInput) != null,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    if (state.isWorking) CircularProgressIndicator(modifier = Modifier.height(18.dp), strokeWidth = 2.dp)
                    else Text("Send code")
                }
            } else {
                OutlinedTextField(
                    value = state.code,
                    onValueChange = viewModel::onCodeChanged,
                    label = { Text("6-digit code") },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                )
                Spacer(Modifier.height(12.dp))
                Button(
                    onClick = viewModel::verify,
                    enabled = !state.isWorking && state.code.length == 6,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text("Verify")
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    TextButton(onClick = viewModel::backToPhone) { Text("Back") }
                    TextButton(onClick = { viewModel.sendCode(activity, resend = true) }, enabled = !state.isWorking) {
                        Text("Resend code")
                    }
                }
            }

            state.error?.let {
                Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 12.dp))
            }
            state.info?.let {
                Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 8.dp))
            }
            Spacer(Modifier.weight(1f))
            LegalLinks(Modifier.padding(top = 24.dp))
        }
    }
}

/** Side by side, or stacked when large text doesn't fit. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun LegalLinks(modifier: Modifier = Modifier) {
    FlowRow(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.Center,
    ) {
        LegalLink("Terms of Use", AppLinks.TERMS_OF_USE_URL)
        LegalLink("Privacy Policy", AppLinks.PRIVACY_POLICY_URL)
    }
}

@Composable
private fun LegalLink(title: String, url: String) {
    val context = LocalContext.current
    TextButton(onClick = { openWebLink(context, url) }) {
        Text(
            title,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurface,
            textDecoration = TextDecoration.Underline,
        )
    }
}

@Composable
private fun AppIcon() {
    val shape = RoundedCornerShape(21.dp)
    Image(
        painter = painterResource(R.drawable.yakyak_icon),
        contentDescription = null,
        modifier = Modifier
            .size(96.dp)
            .clip(shape)
            // The icon is nearly black, so it needs an edge in dark mode.
            .border(1.dp, MaterialTheme.colorScheme.onSurface.copy(alpha = 0.15f), shape),
    )
}
