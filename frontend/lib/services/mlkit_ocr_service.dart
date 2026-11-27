import 'dart:io';
import 'dart:typed_data';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';
import 'vision_ocr_service.dart';

/// Service for local OCR using ML Kit
/// 
/// This handles the second pass of our hybrid pipeline:
/// - Takes cropped cell images from VisionOcrService
/// - Runs ML Kit text recognition locally on device
/// - No API cost, runs in parallel
class MLKitOcrService {
  TextRecognizer? _textRecognizer;
  
  /// Initialize the text recognizer
  Future<void> initialize() async {
    _textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
  }
  
  /// Clean up resources
  Future<void> dispose() async {
    await _textRecognizer?.close();
    _textRecognizer = null;
  }
  
  /// OCR a single cell image
  /// 
  /// [cellImage] - PNG bytes of the cropped cell
  /// Returns detected text or null if nothing found
  Future<String?> ocrCell(Uint8List cellImage) async {
    if (_textRecognizer == null) {
      throw StateError('MLKitOcrService not initialized. Call initialize() first.');
    }
    
    // ML Kit needs a file path, so we save temporarily
    final tempDir = await getTemporaryDirectory();
    final tempFile = File('${tempDir.path}/temp_cell_${DateTime.now().millisecondsSinceEpoch}.png');
    
    try {
      await tempFile.writeAsBytes(cellImage);
      
      final inputImage = InputImage.fromFilePath(tempFile.path);
      final result = await _textRecognizer!.processImage(inputImage);
      
      final text = result.text.trim();
      
      // Clean up the result - we expect numbers
      if (text.isEmpty) return null;
      
      // Try to extract just the numeric part
      final cleanedText = _cleanOcrResult(text);
      return cleanedText.isEmpty ? null : cleanedText;
      
    } finally {
      // Always clean up temp file
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }
  
  /// OCR a cell from a file path
  Future<String?> ocrCellFromPath(String cellImagePath) async {
    if (_textRecognizer == null) {
      throw StateError('MLKitOcrService not initialized. Call initialize() first.');
    }
    
    final inputImage = InputImage.fromFilePath(cellImagePath);
    final result = await _textRecognizer!.processImage(inputImage);
    
    final text = result.text.trim();
    if (text.isEmpty) return null;
    
    return _cleanOcrResult(text);
  }
  
  /// Clean OCR result to extract numeric value
  String _cleanOcrResult(String text) {
    // Remove common OCR artifacts
    var cleaned = text
        .replaceAll(RegExp(r'[^\d+\s]'), '') // Keep only digits, +, and spaces
        .trim();
    
    // Handle arithmetic like "5+3" or "5 + 3"
    final arithmeticMatch = RegExp(r'^(\d+)\s*[+]\s*(\d+)$').firstMatch(cleaned);
    if (arithmeticMatch != null) {
      // Return as "5+3" format (normalized)
      return '${arithmeticMatch.group(1)}+${arithmeticMatch.group(2)}';
    }
    
    // Just return the number
    final numberMatch = RegExp(r'^(\d+)$').firstMatch(cleaned);
    if (numberMatch != null) {
      return numberMatch.group(1)!;
    }
    
    return '';
  }
  
  /// Process all cells in parallel
  /// 
  /// This is the main method for batch processing.
  /// Returns a map of cell index -> detected text
  Future<Map<int, String?>> ocrAllCells(
    VisionOcrService visionService,
    String originalImagePath,
    List<TableCell> cells, {
    int maxConcurrent = 8, // Limit concurrent operations
    void Function(int completed, int total)? onProgress,
  }) async {
    if (_textRecognizer == null) {
      throw StateError('MLKitOcrService not initialized. Call initialize() first.');
    }
    
    final results = <int, String?>{};
    final stopwatch = Stopwatch()..start();
    
    print('🔄 Starting ML Kit OCR on ${cells.length} cells...');
    
    // Process in batches to avoid overwhelming the device
    for (int i = 0; i < cells.length; i += maxConcurrent) {
      final batch = cells.skip(i).take(maxConcurrent).toList();
      
      final futures = batch.map((cell) async {
        final cellIndex = cells.indexOf(cell);
        try {
          final cellImage = await visionService.cropCell(originalImagePath, cell);
          final text = await ocrCell(cellImage);
          return MapEntry(cellIndex, text);
        } catch (e) {
          print('⚠️ Error processing cell $cellIndex: $e');
          return MapEntry(cellIndex, null);
        }
      });
      
      final batchResults = await Future.wait(futures);
      
      for (final entry in batchResults) {
        results[entry.key] = entry.value;
        
        // Update cell if text was detected
        if (entry.value != null) {
          cells[entry.key].detectedText = entry.value;
        }
      }
      
      onProgress?.call(i + batch.length, cells.length);
    }
    
    stopwatch.stop();
    
    final detected = results.values.where((v) => v != null).length;
    print('✓ ML Kit OCR complete: $detected / ${cells.length} cells detected');
    print('⏱️ Time: ${stopwatch.elapsedMilliseconds}ms');
    
    return results;
  }
}

/// Combined hybrid OCR pipeline
/// 
/// This orchestrates the full flow:
/// 1. Vision API for structure
/// 2. ML Kit for cell values
class HybridOcrPipeline {
  final String visionApiKey;
  final VisionOcrService _visionService;
  final MLKitOcrService _mlKitService;
  
  HybridOcrPipeline({required this.visionApiKey})
      : _visionService = VisionOcrService(
          apiKey: visionApiKey,
          generateDebugImage: true,
        ),
        _mlKitService = MLKitOcrService();
  
  /// Initialize ML Kit (call once at app start)
  Future<void> initialize() async {
    await _mlKitService.initialize();
  }
  
  /// Clean up (call when done)
  Future<void> dispose() async {
    await _mlKitService.dispose();
  }
  
  /// Run the full hybrid pipeline
  /// 
  /// [imagePath] - Path to the scanned form image
  /// [useMLKitForNumbers] - If true, use ML Kit for number cells (faster)
  ///                        If false, use only Vision API results
  /// [onProgress] - Callback for progress updates
  Future<HybridOcrResult> process(
    String imagePath, {
    bool useMLKitForNumbers = true,
    void Function(String stage, double progress)? onProgress,
  }) async {
    final totalStopwatch = Stopwatch()..start();
    
    // Stage 1: Vision API for structure (1 API call)
    onProgress?.call('Analyzing document structure...', 0.1);
    print('\n═══════════════════════════════════════════════════════════════');
    print('  STAGE 1: GOOGLE VISION API - STRUCTURE DETECTION');
    print('═══════════════════════════════════════════════════════════════\n');
    
    final visionResult = await _visionService.processImage(imagePath);
    
    onProgress?.call('Found ${visionResult.tables.length} tables, ${visionResult.allCells.length} cells', 0.4);
    
    // Stage 2: ML Kit for number cells (local, parallel)
    if (useMLKitForNumbers && visionResult.allCells.isNotEmpty) {
      onProgress?.call('Processing cells locally...', 0.5);
      print('\n═══════════════════════════════════════════════════════════════');
      print('  STAGE 2: ML KIT - LOCAL CELL OCR');
      print('═══════════════════════════════════════════════════════════════\n');
      
      await _mlKitService.ocrAllCells(
        _visionService,
        imagePath,
        visionResult.allCells,
        onProgress: (completed, total) {
          final progress = 0.5 + (completed / total * 0.4);
          onProgress?.call('Processing cell $completed / $total', progress);
        },
      );
    }
    
    // Stage 3: Generate final results
    onProgress?.call('Generating results...', 0.95);
    
    totalStopwatch.stop();
    
    // Calculate detection stats
    final linkedCells = visionResult.allCells.where((c) => c.detectedText != null).length;
    final detectionRate = visionResult.allCells.isEmpty 
        ? 0.0 
        : linkedCells / visionResult.allCells.length;
    
    final result = HybridOcrResult(
      visionResult: visionResult,
      totalProcessingTimeMs: totalStopwatch.elapsedMilliseconds,
      visionApiTimeMs: visionResult.processingTimeMs,
      mlKitTimeMs: totalStopwatch.elapsedMilliseconds - visionResult.processingTimeMs,
      detectionRate: detectionRate,
      linkedCells: linkedCells,
      totalCells: visionResult.allCells.length,
    );
    
    onProgress?.call('Complete!', 1.0);
    
    // Print summary
    print('\n═══════════════════════════════════════════════════════════════');
    print('  HYBRID PIPELINE COMPLETE');
    print('═══════════════════════════════════════════════════════════════');
    print('  Total time:       ${result.totalProcessingTimeMs}ms');
    print('  Vision API:       ${result.visionApiTimeMs}ms');
    print('  ML Kit (local):   ${result.mlKitTimeMs}ms');
    print('  Detection rate:   ${(result.detectionRate * 100).toStringAsFixed(1)}%');
    print('  Cells detected:   ${result.linkedCells} / ${result.totalCells}');
    print('═══════════════════════════════════════════════════════════════\n');
    
    return result;
  }
  
  /// Get the Vision service for direct access
  VisionOcrService get visionService => _visionService;
  
  /// Get the ML Kit service for direct access
  MLKitOcrService get mlKitService => _mlKitService;
}

/// Result from hybrid OCR pipeline
class HybridOcrResult {
  final VisionOcrResult visionResult;
  final int totalProcessingTimeMs;
  final int visionApiTimeMs;
  final int mlKitTimeMs;
  final double detectionRate;
  final int linkedCells;
  final int totalCells;
  
  HybridOcrResult({
    required this.visionResult,
    required this.totalProcessingTimeMs,
    required this.visionApiTimeMs,
    required this.mlKitTimeMs,
    required this.detectionRate,
    required this.linkedCells,
    required this.totalCells,
  });
  
  /// Get all cells with their detected values
  List<TableCell> get cells => visionResult.allCells;
  
  /// Get detected tables
  List<DetectedTable> get tables => visionResult.tables;
  
  /// Get debug image path
  String? get debugImagePath => visionResult.debugImagePath;
  
  /// Convert to JSON for API response
  Map<String, dynamic> toJson() => {
    'processingTime': {
      'total': totalProcessingTimeMs,
      'visionApi': visionApiTimeMs,
      'mlKit': mlKitTimeMs,
    },
    'detection': {
      'rate': detectionRate,
      'linkedCells': linkedCells,
      'totalCells': totalCells,
    },
    'tables': tables.map((t) => t.toJson()).toList(),
    'cells': cells.map((c) => c.toJson()).toList(),
    'debugImagePath': debugImagePath,
  };
}

// ============================================================================
// USAGE EXAMPLE
// ============================================================================

/// Example usage in your Flutter app:
/// 
/// ```dart
/// class WasteFormScreen extends StatefulWidget {
///   @override
///   _WasteFormScreenState createState() => _WasteFormScreenState();
/// }
/// 
/// class _WasteFormScreenState extends State<WasteFormScreen> {
///   late HybridOcrPipeline _pipeline;
///   HybridOcrResult? _result;
///   String _status = '';
///   double _progress = 0;
///   
///   @override
///   void initState() {
///     super.initState();
///     _pipeline = HybridOcrPipeline(visionApiKey: 'YOUR_API_KEY');
///     _pipeline.initialize();
///   }
///   
///   @override
///   void dispose() {
///     _pipeline.dispose();
///     super.dispose();
///   }
///   
///   Future<void> _processImage(String imagePath) async {
///     setState(() {
///       _status = 'Starting...';
///       _progress = 0;
///     });
///     
///     final result = await _pipeline.process(
///       imagePath,
///       onProgress: (stage, progress) {
///         setState(() {
///           _status = stage;
///           _progress = progress;
///         });
///       },
///     );
///     
///     setState(() {
///       _result = result;
///     });
///   }
///   
///   @override
///   Widget build(BuildContext context) {
///     return Scaffold(
///       body: Column(
///         children: [
///           // Progress indicator
///           LinearProgressIndicator(value: _progress),
///           Text(_status),
///           
///           // Debug image
///           if (_result?.debugImagePath != null)
///             Image.file(File(_result!.debugImagePath!)),
///           
///           // Results
///           if (_result != null)
///             Expanded(
///               child: ListView.builder(
///                 itemCount: _result!.cells.length,
///                 itemBuilder: (context, index) {
///                   final cell = _result!.cells[index];
///                   return ListTile(
///                     title: Text(cell.linkedItemName ?? 'Unknown'),
///                     subtitle: Text('${cell.columnName}: ${cell.detectedText ?? "—"}'),
///                     trailing: cell.needsReview 
///                         ? Icon(Icons.warning, color: Colors.orange)
///                         : Icon(Icons.check, color: Colors.green),
///                   );
///                 },
///               ),
///             ),
///         ],
///       ),
///     );
///   }
/// }
/// ```
