package dev.restubuilds.macremote

import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import dev.restubuilds.macremote.ui.MacRemoteApp

class MainActivity : ComponentActivity() {
    private val app get() = application as App

    override fun onCreate(savedInstanceState: Bundle?) {
        // The app is always dark.
        enableEdgeToEdge(SystemBarStyle.dark(Color.TRANSPARENT), SystemBarStyle.dark(Color.TRANSPARENT))
        super.onCreate(savedInstanceState)
        setContent { MacRemoteApp(app.remote) }
    }

    override fun onStart() {
        super.onStart()
        app.setForeground(true)
    }

    override fun onStop() {
        super.onStop()
        // Turning the phone doesn't end the connection.
        if (!isChangingConfigurations) app.setForeground(false)
    }
}
