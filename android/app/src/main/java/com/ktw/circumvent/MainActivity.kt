package com.ktw.circumvent

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.firebase.auth.FirebaseAuth
import com.ktw.circumvent.ui.CircumventRoot
import com.ktw.circumvent.ui.theme.CircumventTheme

class MainActivity : ComponentActivity() {
    private val auth: FirebaseAuth = FirebaseAuth.getInstance()
    private var signedInUid by mutableStateOf(auth.currentUser?.uid)

    private val authListener = FirebaseAuth.AuthStateListener { firebaseAuth ->
        signedInUid = firebaseAuth.currentUser?.uid
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            CircumventTheme {
                CircumventRoot(
                    signedInUid = signedInUid,
                    onSignOut = { auth.signOut() },
                )
            }
        }
    }

    override fun onStart() {
        super.onStart()
        auth.addAuthStateListener(authListener)
    }

    override fun onStop() {
        auth.removeAuthStateListener(authListener)
        super.onStop()
    }
}
