package com.ktw.circumvent

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.ktw.circumvent.data.FirebaseBootstrap
import com.ktw.circumvent.ui.CircumventRoot
import com.ktw.circumvent.ui.theme.CircumventTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        FirebaseBootstrap.enableOfflinePersistence()
        enableEdgeToEdge()
        setContent {
            CircumventTheme {
                CircumventRoot()
            }
        }
    }
}
