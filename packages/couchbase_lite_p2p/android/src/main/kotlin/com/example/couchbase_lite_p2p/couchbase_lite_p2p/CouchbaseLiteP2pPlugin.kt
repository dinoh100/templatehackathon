package com.example.couchbase_lite_p2p.couchbase_lite_p2p

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.couchbase.lite.*
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.URI

/** CouchbaseLiteP2pPlugin */
class CouchbaseLiteP2pPlugin : FlutterPlugin, MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context

    private lateinit var database: Database
    private lateinit var multipeerSyncManager: MultipeerSyncManager
    private var replicator: Replicator? = null
    private val scope = CoroutineScope(Dispatchers.Main)
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        context = flutterPluginBinding.applicationContext
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, "couchbase_lite_p2p")
        channel.setMethodCallHandler(this)

        initializeCouchbase()
    }

    private fun initializeCouchbase() {
        CouchbaseLite.init(context)
        val config = DatabaseConfiguration()
        database = Database(AppConfig.DATABASE_NAME, config)
        multipeerSyncManager = MultipeerSyncManager(context, database)
        setupDatabaseListeners()
        setupP2PListeners()
    }

    private fun startSyncGatewayReplication(urlString: String) {
        try {
            val url = URI(urlString)
            val target = URLEndpoint(url)
            val config = ReplicatorConfiguration(target)
            config.isContinuous = true
            config.addCollection(database.defaultCollection, null)

            replicator = Replicator(config)

            replicator?.addChangeListener { change ->
                val status = change.status
                val statusStr = when (status.activityLevel) {
                    ReplicatorActivityLevel.STOPPED -> "Stopped"
                    ReplicatorActivityLevel.OFFLINE -> "Offline"
                    ReplicatorActivityLevel.CONNECTING -> "Connecting"
                    ReplicatorActivityLevel.IDLE -> "Idle"
                    ReplicatorActivityLevel.BUSY -> "Busy"
                }

                val errorStr = status.error?.message

                val statusMap = mapOf(
                    "status" to statusStr,
                    "error" to errorStr
                )

                mainHandler.post {
                    channel.invokeMethod("onSyncGatewayStatusChanged", statusMap)
                }
            }

            replicator?.start()
        } catch (e: Exception) {
            println("SyncGateway: Failed to start replication: ${e.message}")
            mainHandler.post {
                channel.invokeMethod("onSyncGatewayStatusChanged", mapOf(
                    "status" to "Error",
                    "error" to e.message
                ))
            }
        }
    }

    private fun setupDatabaseListeners() {
        val collection = database.defaultCollection
        collection.addChangeListener { change ->
            mainHandler.post {
                channel.invokeMethod("onStockDataChanged", null)
            }
        }
    }

    private fun setupP2PListeners() {
        scope.launch {
            multipeerSyncManager.syncState.collect { state ->
                val statusMap = mutableMapOf(
                    "isRunning" to state.isRunning,
                    "myPeerID" to (state.myPeerID ?: ""),
                    "connectedPeers" to state.connectedPeers.size,
                    "status" to state.syncStatus
                )
                if (state.error != null) {
                    statusMap["error"] = state.error
                }
                mainHandler.post {
                    channel.invokeMethod("onP2PStatusChanged", statusMap)
                }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "getStockItems" -> {
                scope.launch {
                    try {
                        val items = getStockItems()
                        result.success(items)
                    } catch (e: Exception) {
                        result.error("DB_ERROR", e.message, null)
                    }
                }
            }
            "updateStockCount" -> {
                val id = call.argument<String>("id")
                val count = call.argument<Int>("count")
                if (id != null && count != null) {
                    scope.launch {
                        try {
                            updateStockCount(id, count)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("DB_ERROR", e.message, null)
                        }
                    }
                } else {
                    result.error("INVALID_ARGS", "id and count are required", null)
                }
            }
            "initSampleData" -> {
                scope.launch {
                    try {
                        initSampleData()
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("DB_ERROR", e.message, null)
                    }
                }
            }
            "increment" -> {
                scope.launch {
                    try {
                        val newCount = incrementCounter()
                        result.success(newCount)
                    } catch (e: Exception) {
                        result.error("DB_ERROR", e.message, null)
                    }
                }
            }
            "getCount" -> {
                scope.launch {
                    try {
                        val count = getCounter()
                        result.success(count)
                    } catch (e: Exception) {
                        result.error("DB_ERROR", e.message, null)
                    }
                }
            }
            "startP2P" -> {
                multipeerSyncManager.start()
                result.success(true)
            }
            "getP2PStatus" -> {
                val state = multipeerSyncManager.syncState.value
                val statusMap = mutableMapOf(
                    "isRunning" to state.isRunning,
                    "myPeerID" to (state.myPeerID ?: ""),
                    "connectedPeers" to state.connectedPeers.size,
                    "status" to state.syncStatus
                )
                if (state.error != null) {
                    statusMap["error"] = state.error
                }
                result.success(statusMap)
            }
            "startSyncGatewayReplication" -> {
                val url = call.argument<String>("url")
                if (url != null) {
                    startSyncGatewayReplication(url)
                    result.success(true)
                } else {
                    result.error("INVALID_ARGS", "URL is required", null)
                }
            }
            else -> {
                result.notImplemented()
            }
        }
    }

    private suspend fun getStockItems(): List<Map<String, Any?>> = withContext(Dispatchers.IO) {
        val collection = database.defaultCollection
        val query = database.createQuery("SELECT META().id, * FROM _ WHERE type = 'stock_item' ORDER BY category, name")
        val results = query.execute()
        val items = mutableListOf<Map<String, Any?>>()
        for (row in results) {
            val dict = row.getDictionary("_")
            if (dict != null) {
                items.add(mapOf(
                    "id" to row.getString("id"),
                    "name" to dict.getString("name"),
                    "category" to dict.getString("category"),
                    "count" to dict.getInt("count"),
                    "unit" to dict.getString("unit"),
                    "minStock" to dict.getInt("minStock")
                ))
            }
        }
        return@withContext items
    }

    private suspend fun updateStockCount(id: String, count: Int) = withContext(Dispatchers.IO) {
        val collection = database.defaultCollection
        val doc = collection.getDocument(id)?.toMutable()
        if (doc != null) {
            doc.setInt("count", count)
            collection.save(doc)
        }
    }

    private suspend fun initSampleData() = withContext(Dispatchers.IO) {
        val collection = database.defaultCollection
        // Check if sample data already exists
        val existingDoc = collection.getDocument("stock_water_bottles")
        if (existingDoc != null) return@withContext

        val sampleItems = listOf(
            mapOf("id" to "stock_water_bottles", "name" to "Water Bottles (0.5L)", "category" to "Beverages", "count" to 240, "unit" to "pcs", "minStock" to 100),
            mapOf("id" to "stock_juice_orange", "name" to "Orange Juice", "category" to "Beverages", "count" to 120, "unit" to "pcs", "minStock" to 50),
            mapOf("id" to "stock_coffee_pods", "name" to "Coffee Pods", "category" to "Beverages", "count" to 500, "unit" to "pcs", "minStock" to 200),
            mapOf("id" to "stock_tea_bags", "name" to "Tea Bags", "category" to "Beverages", "count" to 300, "unit" to "pcs", "minStock" to 100),
            mapOf("id" to "stock_wine_red", "name" to "Red Wine (187ml)", "category" to "Beverages", "count" to 80, "unit" to "bottles", "minStock" to 30),
            mapOf("id" to "stock_wine_white", "name" to "White Wine (187ml)", "category" to "Beverages", "count" to 75, "unit" to "bottles", "minStock" to 30),
            mapOf("id" to "stock_beer_can", "name" to "Beer Cans (330ml)", "category" to "Beverages", "count" to 96, "unit" to "cans", "minStock" to 40),
            mapOf("id" to "stock_sandwich_chicken", "name" to "Chicken Sandwich", "category" to "Catering", "count" to 45, "unit" to "pcs", "minStock" to 20),
            mapOf("id" to "stock_sandwich_veggie", "name" to "Veggie Wrap", "category" to "Catering", "count" to 30, "unit" to "pcs", "minStock" to 15),
            mapOf("id" to "stock_snack_nuts", "name" to "Mixed Nuts (50g)", "category" to "Catering", "count" to 200, "unit" to "packs", "minStock" to 80),
            mapOf("id" to "stock_snack_cookies", "name" to "Butter Cookies", "category" to "Catering", "count" to 150, "unit" to "packs", "minStock" to 60),
            mapOf("id" to "stock_meal_business", "name" to "Business Class Meal", "category" to "Catering", "count" to 24, "unit" to "trays", "minStock" to 12),
            mapOf("id" to "stock_blanket", "name" to "Blankets", "category" to "Comfort", "count" to 60, "unit" to "pcs", "minStock" to 30),
            mapOf("id" to "stock_pillow", "name" to "Pillows", "category" to "Comfort", "count" to 40, "unit" to "pcs", "minStock" to 20),
            mapOf("id" to "stock_headset", "name" to "Headsets", "category" to "Comfort", "count" to 150, "unit" to "pcs", "minStock" to 50),
            mapOf("id" to "stock_amenity_kit", "name" to "Amenity Kits", "category" to "Comfort", "count" to 35, "unit" to "pcs", "minStock" to 15),
            mapOf("id" to "stock_safety_card", "name" to "Safety Cards", "category" to "Safety", "count" to 180, "unit" to "pcs", "minStock" to 100),
            mapOf("id" to "stock_life_vest", "name" to "Life Vests", "category" to "Safety", "count" to 190, "unit" to "pcs", "minStock" to 180),
            mapOf("id" to "stock_first_aid", "name" to "First Aid Kits", "category" to "Safety", "count" to 6, "unit" to "kits", "minStock" to 4),
            mapOf("id" to "stock_duty_free_perfume", "name" to "Perfume Sets", "category" to "Duty Free", "count" to 20, "unit" to "pcs", "minStock" to 10),
            mapOf("id" to "stock_duty_free_chocolate", "name" to "Premium Chocolates", "category" to "Duty Free", "count" to 40, "unit" to "boxes", "minStock" to 15),
            mapOf("id" to "stock_duty_free_watch", "name" to "Watches", "category" to "Duty Free", "count" to 8, "unit" to "pcs", "minStock" to 3)
        )

        for (item in sampleItems) {
            val doc = MutableDocument(item["id"] as String)
            doc.setString("type", "stock_item")
            doc.setString("name", item["name"] as String)
            doc.setString("category", item["category"] as String)
            doc.setInt("count", item["count"] as Int)
            doc.setString("unit", item["unit"] as String)
            doc.setInt("minStock", item["minStock"] as Int)
            collection.save(doc)
        }
    }

    private suspend fun incrementCounter(): Int = withContext(Dispatchers.IO) {
        val collection = database.defaultCollection
        val doc = collection.getDocument("counter")?.toMutable() ?: MutableDocument("counter")
        val count = doc.getInt("count")
        val newCount = count + 1
        doc.setInt("count", newCount)
        collection.save(doc)
        return@withContext newCount
    }

    private suspend fun getCounter(): Int = withContext(Dispatchers.IO) {
        val collection = database.defaultCollection
        val doc = collection.getDocument("counter")
        return@withContext doc?.getInt("count") ?: 0
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        multipeerSyncManager.stop()
        replicator?.stop()
        try {
            database.close()
        } catch (e: Exception) {
            // Ignore
        }
    }
}
