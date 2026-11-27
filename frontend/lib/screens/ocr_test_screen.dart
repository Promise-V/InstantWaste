import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'vision_ocr_service.dart';

/// Standalone test screen for Vision OCR Service
/// 
/// HOW TO USE:
/// 1. Drop this file + vision_ocr_service.dart into your lib/screens/ folder
/// 2. Add a temporary route in your app (see bottom of file)
/// 3. Navigate to it to test
/// 4. Remove when done testing
/// 
/// REQUIRED DEPENDENCIES (you probably have most):
///   image_picker: ^1.0.4
///   http: ^1.1.0
///   image: ^4.1.3
///   path_provider: ^2.1.1

class OcrTestScreen extends StatefulWidget {
  const OcrTestScreen({super.key});

  @override
  State<OcrTestScreen> createState() => _OcrTestScreenState();
}

class _OcrTestScreenState extends State<OcrTestScreen> {
  // ============================================================
  // ⚠️ PUT YOUR API KEY HERE FOR TESTING
  // ============================================================
  static const String _apiKey = 'YOUR_GOOGLE_VISION_API_KEY_HERE';
  // ============================================================
  
  final ImagePicker _picker = ImagePicker();
  
  String? _imagePath;
  String? _debugImagePath;
  VisionOcrResult? _result;
  
  bool _isProcessing = false;
  String _status = 'Ready. Pick an image to test.';
  int _currentStep = 0;
  
  // For viewing individual tables
  int _selectedTableIndex = -1; // -1 = show all
  
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('OCR Test Lab'),
        backgroundColor: Colors.deepPurple,
        foregroundColor: Colors.white,
        actions: [
          if (_result != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _reset,
              tooltip: 'Reset',
            ),
        ],
      ),
      body: Column(
        children: [
          // Status bar
          _buildStatusBar(),
          
          // Main content
          Expanded(
            child: _result == null 
                ? _buildPickerView() 
                : _buildResultsView(),
          ),
        ],
      ),
      floatingActionButton: _result == null && !_isProcessing
          ? FloatingActionButton.extended(
              onPressed: _pickAndProcess,
              icon: const Icon(Icons.camera_alt),
              label: const Text('Pick Image'),
              backgroundColor: Colors.deepPurple,
            )
          : null,
    );
  }
  
  Widget _buildStatusBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      color: _isProcessing ? Colors.orange.shade100 : Colors.grey.shade100,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_isProcessing)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              if (_isProcessing) const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _status,
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: _isProcessing ? Colors.orange.shade900 : Colors.black87,
                  ),
                ),
              ),
            ],
          ),
          if (_isProcessing) ...[
            const SizedBox(height: 8),
            _buildStepIndicator(),
          ],
        ],
      ),
    );
  }
  
  Widget _buildStepIndicator() {
    final steps = [
      'Upload',
      'Vision API',
      'Table Detection',
      'Cell Creation',
      'Debug Image',
    ];
    
    return Row(
      children: List.generate(steps.length, (index) {
        final isComplete = index < _currentStep;
        final isCurrent = index == _currentStep;
        
        return Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 2),
            height: 4,
            decoration: BoxDecoration(
              color: isComplete 
                  ? Colors.green 
                  : isCurrent 
                      ? Colors.orange 
                      : Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        );
      }),
    );
  }
  
  Widget _buildPickerView() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.document_scanner,
            size: 80,
            color: Colors.grey.shade400,
          ),
          const SizedBox(height: 16),
          Text(
            'Vision OCR Test Lab',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text(
            'Pick a waste form image to test\nthe hybrid OCR pipeline',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade600),
          ),
          const SizedBox(height: 32),
          if (_apiKey == 'YOUR_GOOGLE_VISION_API_KEY_HERE')
            Container(
              padding: const EdgeInsets.all(16),
              margin: const EdgeInsets.symmetric(horizontal: 32),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.red.shade200),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning, color: Colors.red),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Set your API key in _apiKey constant at top of file!',
                      style: TextStyle(color: Colors.red),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
  
  Widget _buildResultsView() {
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          // Tab bar
          Container(
            color: Colors.deepPurple.shade50,
            child: const TabBar(
              labelColor: Colors.deepPurple,
              unselectedLabelColor: Colors.grey,
              indicatorColor: Colors.deepPurple,
              tabs: [
                Tab(icon: Icon(Icons.image), text: 'Debug Image'),
                Tab(icon: Icon(Icons.grid_on), text: 'Cells'),
                Tab(icon: Icon(Icons.data_object), text: 'Raw Data'),
              ],
            ),
          ),
          
          // Tab content
          Expanded(
            child: TabBarView(
              children: [
                _buildDebugImageTab(),
                _buildCellsTab(),
                _buildRawDataTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }
  
  Widget _buildDebugImageTab() {
    if (_debugImagePath == null) {
      return const Center(child: Text('No debug image generated'));
    }
    
    return Column(
      children: [
        // Legend
        Container(
          padding: const EdgeInsets.all(8),
          color: Colors.grey.shade100,
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _LegendItem(color: Colors.green, label: 'Text'),
              _LegendItem(color: Colors.red, label: 'Numbers'),
              _LegendItem(color: Colors.blue, label: 'Tables'),
              _LegendItem(color: Colors.orange, label: 'Empty Cells'),
              _LegendItem(color: Colors.cyan, label: 'Linked Cells'),
            ],
          ),
        ),
        
        // Image (zoomable)
        Expanded(
          child: InteractiveViewer(
            minScale: 0.5,
            maxScale: 4.0,
            child: Image.file(
              File(_debugImagePath!),
              fit: BoxFit.contain,
            ),
          ),
        ),
      ],
    );
  }
  
  Widget _buildCellsTab() {
    if (_result == null) return const SizedBox();
    
    final cells = _selectedTableIndex == -1
        ? _result!.allCells
        : _result!.allCells.where((c) => c.tableIndex == _selectedTableIndex).toList();
    
    final linkedCount = cells.where((c) => c.detectedText != null).length;
    
    return Column(
      children: [
        // Table filter
        Container(
          padding: const EdgeInsets.all(8),
          color: Colors.grey.shade100,
          child: Row(
            children: [
              const Text('Filter: '),
              const SizedBox(width: 8),
              DropdownButton<int>(
                value: _selectedTableIndex,
                items: [
                  const DropdownMenuItem(value: -1, child: Text('All Tables')),
                  ..._result!.tables.map((t) => DropdownMenuItem(
                    value: t.index,
                    child: Text(t.name),
                  )),
                ],
                onChanged: (value) {
                  setState(() => _selectedTableIndex = value ?? -1);
                },
              ),
              const Spacer(),
              Text(
                '$linkedCount / ${cells.length} detected',
                style: TextStyle(
                  color: linkedCount == cells.length ? Colors.green : Colors.orange,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        
        // Cell list
        Expanded(
          child: ListView.builder(
            itemCount: cells.length,
            itemBuilder: (context, index) {
              final cell = cells[index];
              final hasValue = cell.detectedText != null;
              
              return ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: hasValue ? Colors.green.shade100 : Colors.orange.shade100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: Text(
                      cell.detectedText ?? '—',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: hasValue ? Colors.green.shade900 : Colors.orange.shade900,
                      ),
                    ),
                  ),
                ),
                title: Text(cell.linkedItemName ?? 'Unknown Item'),
                subtitle: Text(
                  '${cell.tableName} • ${cell.columnName} • Row ${cell.rowIndex}',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
                trailing: cell.needsReview
                    ? const Icon(Icons.warning_amber, color: Colors.orange)
                    : hasValue
                        ? const Icon(Icons.check_circle, color: Colors.green)
                        : const Icon(Icons.help_outline, color: Colors.grey),
              );
            },
          ),
        ),
      ],
    );
  }
  
  Widget _buildRawDataTab() {
    if (_result == null) return const SizedBox();
    
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildStatCard('Processing Time', '${_result!.processingTimeMs}ms'),
          _buildStatCard('Total Text Blocks', '${_result!.allBlocks.length}'),
          _buildStatCard('Number Blocks', '${_result!.numberBlocks.length}'),
          _buildStatCard('Tables Detected', '${_result!.tables.length}'),
          _buildStatCard('Total Cells', '${_result!.allCells.length}'),
          _buildStatCard(
            'Detection Rate',
            '${(_result!.allCells.where((c) => c.detectedText != null).length / _result!.allCells.length * 100).toStringAsFixed(1)}%',
          ),
          
          const SizedBox(height: 16),
          const Text('Tables:', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          
          ..._result!.tables.map((table) => Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(table.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text('Type: ${table.type}'),
                  Text('Columns: ${table.columnHeaders.join(", ")}'),
                  Text('Bounds: (${table.xStart}, ${table.yStart}) → (${table.xEnd}, ${table.yEnd})'),
                  Text('Cells: ${table.cells.length}'),
                ],
              ),
            ),
          )),
        ],
      ),
    );
  }
  
  Widget _buildStatCard(String label, String value) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label),
            Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }
  
  Future<void> _pickAndProcess() async {
    if (_apiKey == 'YOUR_GOOGLE_VISION_API_KEY_HERE') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please set your API key first!'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    
    // Pick image
    final XFile? image = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 4000,
      maxHeight: 4000,
    );
    
    if (image == null) return;
    
    setState(() {
      _imagePath = image.path;
      _isProcessing = true;
      _currentStep = 0;
      _status = 'Image selected, starting processing...';
    });
    
    try {
      // Create service
      final service = VisionOcrService(
        apiKey: _apiKey,
        generateDebugImage: true,
      );
      
      // Process with status updates
      setState(() {
        _currentStep = 1;
        _status = 'Calling Google Vision API...';
      });
      
      final result = await service.processImage(image.path);
      
      setState(() {
        _currentStep = 4;
        _status = 'Complete!';
        _result = result;
        _debugImagePath = result.debugImagePath;
        _isProcessing = false;
      });
      
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _status = 'Error: $e';
      });
      
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }
  
  void _reset() {
    setState(() {
      _imagePath = null;
      _debugImagePath = null;
      _result = null;
      _isProcessing = false;
      _status = 'Ready. Pick an image to test.';
      _currentStep = 0;
      _selectedTableIndex = -1;
    });
  }
}

class _LegendItem extends StatelessWidget {
  final Color color;
  final String label;
  
  const _LegendItem({required this.color, required this.label});
  
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11)),
      ],
    );
  }
}

// ============================================================================
// HOW TO ADD THIS TO YOUR APP FOR TESTING
// ============================================================================
// 
// Option 1: Add a debug button somewhere in your app
// 
//   ElevatedButton(
//     onPressed: () => Navigator.push(
//       context,
//       MaterialPageRoute(builder: (_) => const OcrTestScreen()),
//     ),
//     child: Text('🧪 OCR Test Lab'),
//   )
// 
// Option 2: Add to your routes (if using named routes)
// 
//   routes: {
//     '/ocr-test': (context) => const OcrTestScreen(),
//     // ... your other routes
//   }
//   
//   // Then navigate with:
//   Navigator.pushNamed(context, '/ocr-test');
// 
// Option 3: Make it the home screen temporarily
// 
//   home: const OcrTestScreen(), // Instead of your normal home
// 
// ============================================================================
