package com.ktw.circumvent.ui

import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import com.ktw.circumvent.util.PhoneEntry
import com.ktw.circumvent.util.PhoneVisualTransformation

/**
 * A phone number box that adds the punctuation while typing.
 *
 * Keep [value] in Compose state, not in a flow: a flow can hand back an older value during fast
 * typing, which moves the cursor.
 */
@Composable
fun PhoneNumberField(
    value: TextFieldValue,
    onValueChange: (TextFieldValue) -> Unit,
    modifier: Modifier = Modifier,
) {
    OutlinedTextField(
        value = value,
        onValueChange = { onValueChange(PhoneEntry.edited(value, it)) },
        label = { Text("Phone number") },
        modifier = modifier,
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
        visualTransformation = PhoneVisualTransformation,
    )
}
