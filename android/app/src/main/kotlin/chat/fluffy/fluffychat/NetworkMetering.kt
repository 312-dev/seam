// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

package chat.fluffy.fluffychat

import android.content.Context
import android.net.ConnectivityManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Tells lib/utils/network_metering.dart whether the connection in use is
 * metered (mobile data, or a Wi-Fi network the user marked as metered), so a
 * setting that limits downloads to Wi-Fi can tell.
 *
 * - `isMetered` answers true when the active network is metered, and also
 *   when there is no active network.
 */
class NetworkMetering(private val context: Context) : MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isMetered" -> {
                val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                result.success(manager == null || manager.activeNetwork == null || manager.isActiveNetworkMetered)
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        const val CHANNEL_NAME = "chat.fluffy.fluffychat/network"
    }
}
