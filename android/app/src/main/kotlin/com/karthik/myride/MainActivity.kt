package com.karthik.myride

import com.karthik.myride.ride.RideBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {

    private var rideBridge: RideBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        rideBridge = RideBridge(applicationContext).also { it.attach(flutterEngine) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        rideBridge?.detach()
        rideBridge = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
