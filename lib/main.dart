import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:couchbase_lite_p2p/couchbase_lite_p2p.dart';

// ============================================================
// CONFIGURATION - Update these values for your local setup
// ============================================================
// Your computer's local IP address (find with: ipconfig getifaddr en0)
// Android emulator uses 10.0.2.2 to reach the host machine automatically
const String syncGatewayHost = '192.168.86.142';
const int syncGatewayPort = 4984;
const String syncGatewayDatabase = 'main';
// ============================================================

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CroatiaAirlinesStockApp());
}

// Croatia Airlines brand colors
class CAColors {
  static const Color primaryBlue = Color(0xFF003366);
  static const Color darkBlue = Color(0xFF002244);
  static const Color accentRed = Color(0xFFCC0000);
  static const Color lightBlue = Color(0xFF4A90D9);
  static const Color backgroundGrey = Color(0xFFF5F6FA);
  static const Color cardWhite = Color(0xFFFFFFFF);
  static const Color textDark = Color(0xFF1A1A2E);
  static const Color textMuted = Color(0xFF6B7280);
  static const Color successGreen = Color(0xFF10B981);
  static const Color warningOrange = Color(0xFFF59E0B);
  static const Color dangerRed = Color(0xFFEF4444);
}

class CroatiaAirlinesStockApp extends StatelessWidget {
  const CroatiaAirlinesStockApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Croatia Airlines Stock',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: CAColors.primaryBlue,
          primary: CAColors.primaryBlue,
          secondary: CAColors.accentRed,
          surface: CAColors.cardWhite,
          background: CAColors.backgroundGrey,
        ),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: CAColors.primaryBlue,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        scaffoldBackgroundColor: CAColors.backgroundGrey,
        cardTheme: CardThemeData(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          color: CAColors.cardWhite,
        ),
      ),
      home: const StockHomePage(),
    );
  }
}

class StockItem {
  final String id;
  final String name;
  final String category;
  int count;
  final String unit;
  final int minStock;

  StockItem({
    required this.id,
    required this.name,
    required this.category,
    required this.count,
    required this.unit,
    required this.minStock,
  });

  factory StockItem.fromMap(Map<String, dynamic> map) {
    return StockItem(
      id: map['id'] as String,
      name: map['name'] as String,
      category: map['category'] as String,
      count: map['count'] as int,
      unit: map['unit'] as String,
      minStock: map['minStock'] as int,
    );
  }

  bool get isLowStock => count <= minStock;
  bool get isCritical => count <= (minStock * 0.5).round();
}

class StockHomePage extends StatefulWidget {
  const StockHomePage({super.key});

  @override
  State<StockHomePage> createState() => _StockHomePageState();
}

class _StockHomePageState extends State<StockHomePage> {
  final _couchbaseLiteP2p = CouchbaseLiteP2p();

  List<StockItem> _stockItems = [];
  String _syncStatus = 'Connecting...';
  String _p2pStatus = 'Stopped';
  int _connectedPeers = 0;
  String _selectedCategory = 'All';
  String _searchQuery = '';
  bool _isLoading = true;
  StreamSubscription? _stockSub;
  StreamSubscription? _syncSub;
  StreamSubscription? _p2pSub;

  List<String> get _categories {
    final cats = _stockItems.map((e) => e.category).toSet().toList();
    cats.sort();
    return ['All', ...cats];
  }

  List<StockItem> get _filteredItems {
    var items = _stockItems;
    if (_selectedCategory != 'All') {
      items = items.where((i) => i.category == _selectedCategory).toList();
    }
    if (_searchQuery.isNotEmpty) {
      items = items
          .where((i) => i.name.toLowerCase().contains(_searchQuery.toLowerCase()))
          .toList();
    }
    return items;
  }

  int get _lowStockCount => _stockItems.where((i) => i.isLowStock).length;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    _stockSub = _couchbaseLiteP2p.onStockDataChanged.listen((_) {
      _loadStockItems();
    });

    _syncSub = _couchbaseLiteP2p.onSyncGatewayStatusChanged.listen((status) {
      setState(() {
        _syncStatus = status['status'] as String;
      });
    });

    _p2pSub = _couchbaseLiteP2p.onP2PStatusChanged.listen((status) {
      setState(() {
        _p2pStatus = status['status'] as String;
        _connectedPeers = status['connectedPeers'] as int;
      });
    });

    await _requestPermissionsAndStartP2P();
    await _startReplication();
    await _couchbaseLiteP2p.initSampleData();
    await _loadStockItems();
  }

  Future<void> _requestPermissionsAndStartP2P() async {
    await [
      Permission.location,
      Permission.bluetooth,
      Permission.bluetoothScan,
      Permission.bluetoothAdvertise,
      Permission.bluetoothConnect,
      Permission.nearbyWifiDevices,
    ].request();
    _couchbaseLiteP2p.startP2P();
  }

  Future<void> _startReplication() async {
    try {
      final host = Platform.isAndroid ? '10.0.2.2' : syncGatewayHost;
      final url = 'ws://$host:$syncGatewayPort/$syncGatewayDatabase';
      await _couchbaseLiteP2p.startSyncGatewayReplication(url);
    } catch (e) {
      debugPrint("Failed to start replication: $e");
    }
  }

  Future<void> _loadStockItems() async {
    try {
      final items = await _couchbaseLiteP2p.getStockItems();
      setState(() {
        _stockItems = items.map((m) => StockItem.fromMap(m)).toList();
        _isLoading = false;
      });
    } catch (e) {
      debugPrint("Failed to load stock items: $e");
      setState(() => _isLoading = false);
    }
  }

  Future<void> _updateCount(StockItem item, int delta) async {
    final newCount = (item.count + delta).clamp(0, 99999);
    setState(() => item.count = newCount);
    await _couchbaseLiteP2p.updateStockCount(item.id, newCount);
  }

  @override
  void dispose() {
    _stockSub?.cancel();
    _syncSub?.cancel();
    _p2pSub?.cancel();
    _couchbaseLiteP2p.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Center(
                child: Text(
                  'CA',
                  style: TextStyle(
                    color: CAColors.primaryBlue,
                    fontWeight: FontWeight.w900,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Stock Manager',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
                Text(
                  'Croatia Airlines',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w300),
                ),
              ],
            ),
          ],
        ),
        actions: [
          _buildSyncIndicator(),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: _buildSearchBar(),
        ),
      ),
      body: Column(
        children: [
          _buildStatusBar(),
          _buildCategoryTabs(),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _filteredItems.isEmpty
                    ? _buildEmptyState()
                    : _buildStockList(),
          ),
        ],
      ),
    );
  }

  Widget _buildSyncIndicator() {
    final isConnected = _syncStatus == 'Idle' || _syncStatus == 'Busy';
    return Tooltip(
      message: 'Sync: $_syncStatus | P2P: $_p2pStatus ($_connectedPeers peers)',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isConnected ? CAColors.successGreen.withOpacity(0.2) : Colors.white.withOpacity(0.15),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: isConnected ? CAColors.successGreen : CAColors.warningOrange,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              isConnected ? 'Synced' : _syncStatus,
              style: TextStyle(
                fontSize: 12,
                color: isConnected ? CAColors.successGreen : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: TextField(
        onChanged: (v) => setState(() => _searchQuery = v),
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          hintText: 'Search items...',
          hintStyle: TextStyle(color: Colors.white.withOpacity(0.5)),
          prefixIcon: Icon(Icons.search, color: Colors.white.withOpacity(0.7)),
          filled: true,
          fillColor: Colors.white.withOpacity(0.12),
          contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: CAColors.cardWhite,
      child: Row(
        children: [
          _buildStatChip(
            Icons.inventory_2_outlined,
            '${_stockItems.length}',
            'Total Items',
            CAColors.primaryBlue,
          ),
          const SizedBox(width: 12),
          _buildStatChip(
            Icons.warning_amber_rounded,
            '$_lowStockCount',
            'Low Stock',
            _lowStockCount > 0 ? CAColors.dangerRed : CAColors.successGreen,
          ),
          const SizedBox(width: 12),
          _buildStatChip(
            Icons.devices_other,
            '$_connectedPeers',
            'Peers',
            CAColors.lightBlue,
          ),
        ],
      ),
    );
  }

  Widget _buildStatChip(IconData icon, String value, String label, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 6),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: color)),
                Text(label, style: TextStyle(fontSize: 10, color: CAColors.textMuted)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryTabs() {
    return Container(
      height: 44,
      margin: const EdgeInsets.only(top: 8),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: _categories.length,
        itemBuilder: (context, index) {
          final cat = _categories[index];
          final isSelected = cat == _selectedCategory;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: ChoiceChip(
              label: Text(cat),
              selected: isSelected,
              onSelected: (_) => setState(() => _selectedCategory = cat),
              selectedColor: CAColors.primaryBlue,
              labelStyle: TextStyle(
                color: isSelected ? Colors.white : CAColors.textDark,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                fontSize: 13,
              ),
              backgroundColor: CAColors.cardWhite,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                  color: isSelected ? CAColors.primaryBlue : Colors.grey.shade300,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.inventory_2_outlined, size: 64, color: Colors.grey.shade300),
          const SizedBox(height: 12),
          Text('No items found', style: TextStyle(color: CAColors.textMuted, fontSize: 16)),
        ],
      ),
    );
  }

  Widget _buildStockList() {
    // Group by category
    final grouped = <String, List<StockItem>>{};
    for (final item in _filteredItems) {
      grouped.putIfAbsent(item.category, () => []).add(item);
    }
    final sortedCategories = grouped.keys.toList()..sort();

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 80),
      itemCount: sortedCategories.length,
      itemBuilder: (context, catIndex) {
        final category = sortedCategories[catIndex];
        final items = grouped[category]!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (catIndex > 0) const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Row(
                children: [
                  Icon(_categoryIcon(category), size: 18, color: CAColors.primaryBlue),
                  const SizedBox(width: 8),
                  Text(
                    category.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: CAColors.primaryBlue,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Divider(color: Colors.grey.shade300)),
                ],
              ),
            ),
            ...items.map((item) => _buildStockCard(item)),
          ],
        );
      },
    );
  }

  IconData _categoryIcon(String category) {
    switch (category) {
      case 'Beverages':
        return Icons.local_drink;
      case 'Catering':
        return Icons.restaurant;
      case 'Comfort':
        return Icons.airline_seat_recline_extra;
      case 'Safety':
        return Icons.health_and_safety;
      case 'Duty Free':
        return Icons.shopping_bag;
      default:
        return Icons.category;
    }
  }

  Widget _buildStockCard(StockItem item) {
    Color statusColor;
    String statusLabel;
    if (item.isCritical) {
      statusColor = CAColors.dangerRed;
      statusLabel = 'CRITICAL';
    } else if (item.isLowStock) {
      statusColor = CAColors.warningOrange;
      statusLabel = 'LOW';
    } else {
      statusColor = CAColors.successGreen;
      statusLabel = 'OK';
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            // Status indicator
            Container(
              width: 4,
              height: 48,
              decoration: BoxDecoration(
                color: statusColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 12),
            // Item info
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: CAColors.textDark,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: statusColor.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: statusColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Min: ${item.minStock} ${item.unit}',
                        style: const TextStyle(fontSize: 11, color: CAColors.textMuted),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // Counter controls
            Container(
              decoration: BoxDecoration(
                color: CAColors.backgroundGrey,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  _buildCountButton(
                    Icons.remove,
                    () => _updateCount(item, -1),
                    enabled: item.count > 0,
                  ),
                  Container(
                    width: 56,
                    alignment: Alignment.center,
                    child: Column(
                      children: [
                        Text(
                          '${item.count}',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 18,
                            color: statusColor == CAColors.dangerRed
                                ? CAColors.dangerRed
                                : CAColors.textDark,
                          ),
                        ),
                        Text(
                          item.unit,
                          style: const TextStyle(fontSize: 9, color: CAColors.textMuted),
                        ),
                      ],
                    ),
                  ),
                  _buildCountButton(
                    Icons.add,
                    () => _updateCount(item, 1),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCountButton(IconData icon, VoidCallback onPressed, {bool enabled = true}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: enabled ? onPressed : null,
        onLongPress: enabled
            ? () {
                // Long press for bulk adjustment
                _showBulkAdjustDialog(icon == Icons.add);
              }
            : null,
        child: Container(
          width: 36,
          height: 44,
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 18,
            color: enabled ? CAColors.primaryBlue : Colors.grey.shade400,
          ),
        ),
      ),
    );
  }

  void _showBulkAdjustDialog(bool isAdd) {
    // Could implement a bulk adjust dialog here
  }
}
