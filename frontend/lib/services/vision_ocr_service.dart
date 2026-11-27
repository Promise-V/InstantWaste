import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// Represents a detected text block with its bounding box
class TextBlock {
  final String text;
  final int x; // Left edge
  final int y; // Top edge
  final int width;
  final int height;
  final double confidence;
  
  // Computed properties
  int get centerX => x + (width ~/ 2);
  int get centerY => y + (height ~/ 2);
  int get right => x + width;
  int get bottom => y + height;

  TextBlock({
    required this.text,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.confidence = 0.0,
  });

  /// Check if this block is likely a number (for filtering)
  bool get isNumeric => RegExp(r'^\d+$').hasMatch(text.trim());
  
  /// Check if this looks like arithmetic (e.g., "5+3")
  bool get isArithmetic => RegExp(r'^\d+\s*[+]\s*\d+$').hasMatch(text.trim());
  
  /// Evaluate arithmetic if present, returns null if not arithmetic
  int? evaluateArithmetic() {
    if (!isArithmetic) return null;
    final match = RegExp(r'^(\d+)\s*[+]\s*(\d+)$').firstMatch(text.trim());
    if (match != null) {
      return int.parse(match.group(1)!) + int.parse(match.group(2)!);
    }
    return null;
  }

  @override
  String toString() => "'$text' at ($x, $y) [${width}x$height]";

  Map<String, dynamic> toJson() => {
    'text': text,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'confidence': confidence,
  };

  factory TextBlock.fromJson(Map<String, dynamic> json) => TextBlock(
    text: json['text'] as String,
    x: json['x'] as int,
    y: json['y'] as int,
    width: json['width'] as int,
    height: json['height'] as int,
    confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
  );
}

/// Represents a table cell with its position and associated data
class TableCell {
  final int tableIndex;
  final String tableName;
  final int rowIndex;
  final String columnName; // "ITEM", "SIZE", "OPEN", "SWING", "CLOSE", "COUNT"
  final int x, y, width, height;
  String? detectedText;
  String? linkedItemName; // The item this cell belongs to
  bool needsReview;

  TableCell({
    required this.tableIndex,
    required this.tableName,
    required this.rowIndex,
    required this.columnName,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.detectedText,
    this.linkedItemName,
    this.needsReview = false,
  });

  int get centerX => x + (width ~/ 2);
  int get centerY => y + (height ~/ 2);

  Map<String, dynamic> toJson() => {
    'tableIndex': tableIndex,
    'tableName': tableName,
    'rowIndex': rowIndex,
    'columnName': columnName,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'detectedText': detectedText,
    'linkedItemName': linkedItemName,
    'needsReview': needsReview,
  };
}

/// Represents a detected table structure
class DetectedTable {
  final int index;
  final String name;
  final String type; // "COMPLETED_WASTE_2COL", "RAW_WASTE_5COL", "RAW_WASTE_3COL"
  final int xStart, xEnd, yStart, yEnd;
  final List<String> columnHeaders;
  final Map<String, ColumnBoundary> columnBoundaries;
  final List<TableCell> cells;

  DetectedTable({
    required this.index,
    required this.name,
    required this.type,
    required this.xStart,
    required this.xEnd,
    required this.yStart,
    required this.yEnd,
    required this.columnHeaders,
    required this.columnBoundaries,
    List<TableCell>? cells,
  }) : cells = cells ?? [];

  Map<String, dynamic> toJson() => {
    'index': index,
    'name': name,
    'type': type,
    'bounds': {'xStart': xStart, 'xEnd': xEnd, 'yStart': yStart, 'yEnd': yEnd},
    'columnHeaders': columnHeaders,
    'columnBoundaries': columnBoundaries.map((k, v) => MapEntry(k, v.toJson())),
    'cellCount': cells.length,
  };
}

/// Column boundary information
class ColumnBoundary {
  final String name;
  final int headerX;
  final int xStart;
  final int xEnd;

  ColumnBoundary({
    required this.name,
    required this.headerX,
    required this.xStart,
    required this.xEnd,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'headerX': headerX,
    'xStart': xStart,
    'xEnd': xEnd,
  };
}

/// Result from Vision OCR processing
class VisionOcrResult {
  final List<TextBlock> allBlocks;
  final List<TextBlock> numberBlocks;
  final List<DetectedTable> tables;
  final List<TableCell> allCells;
  final String? debugImagePath;
  final int processingTimeMs;

  VisionOcrResult({
    required this.allBlocks,
    required this.numberBlocks,
    required this.tables,
    required this.allCells,
    this.debugImagePath,
    required this.processingTimeMs,
  });

  Map<String, dynamic> toJson() => {
    'totalBlocks': allBlocks.length,
    'numberBlocks': numberBlocks.length,
    'tables': tables.map((t) => t.toJson()).toList(),
    'totalCells': allCells.length,
    'debugImagePath': debugImagePath,
    'processingTimeMs': processingTimeMs,
  };
}

/// Main Vision OCR Service
class VisionOcrService {
  final String apiKey;
  final bool generateDebugImage;

  VisionOcrService({
    required this.apiKey,
    this.generateDebugImage = true,
  });

  /// Process an image and return structured OCR results
  Future<VisionOcrResult> processImage(String imagePath) async {
    final stopwatch = Stopwatch()..start();

    // Step 1: Call Google Vision API
    print('📡 Calling Google Vision API...');
    final blocks = await _callVisionApi(imagePath);
    print('✓ Found ${blocks.length} text blocks');

    // Step 2: Filter numeric blocks
    final numberBlocks = blocks.where((b) => b.isNumeric || b.isArithmetic).toList();
    print('✓ Found ${numberBlocks.length} numeric blocks');

    // Step 3: Detect table structure
    print('📊 Detecting table structure...');
    final tables = _detectTables(blocks);
    print('✓ Found ${tables.length} tables');

    // Step 4: Create cells from table structure
    print('📦 Creating cell grid...');
    final allCells = _createCellGrid(tables, blocks);
    print('✓ Created ${allCells.length} cells');

    // Step 5: Link cells to detected text
    print('🔗 Linking cells to detected text...');
    _linkCellsToText(allCells, blocks);

    // Step 6: Generate debug image if requested
    String? debugImagePath;
    if (generateDebugImage) {
      print('🎨 Generating debug image...');
      debugImagePath = await _generateDebugImage(imagePath, blocks, tables, allCells);
      print('✓ Debug image saved to: $debugImagePath');
    }

    stopwatch.stop();
    print('⏱️ Total processing time: ${stopwatch.elapsedMilliseconds}ms');

    return VisionOcrResult(
      allBlocks: blocks,
      numberBlocks: numberBlocks,
      tables: tables,
      allCells: allCells,
      debugImagePath: debugImagePath,
      processingTimeMs: stopwatch.elapsedMilliseconds,
    );
  }

  /// Call Google Vision API and parse response
  Future<List<TextBlock>> _callVisionApi(String imagePath) async {
    final imageBytes = await File(imagePath).readAsBytes();
    final base64Image = base64Encode(imageBytes);

    final requestBody = {
      'requests': [
        {
          'image': {'content': base64Image},
          'features': [
            {'type': 'DOCUMENT_TEXT_DETECTION', 'maxResults': 1}
          ]
        }
      ]
    };

    final response = await http.post(
      Uri.parse('https://vision.googleapis.com/v1/images:annotate?key=$apiKey'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(requestBody),
    );

    if (response.statusCode != 200) {
      throw Exception('Vision API error: ${response.statusCode} - ${response.body}');
    }

    final jsonResponse = jsonDecode(response.body);
    final responses = jsonResponse['responses'] as List;
    
    if (responses.isEmpty || responses[0]['fullTextAnnotation'] == null) {
      print('⚠️ No text detected in image');
      return [];
    }

    return _parseVisionResponse(responses[0]);
  }

  /// Parse Vision API response into TextBlocks
  List<TextBlock> _parseVisionResponse(Map<String, dynamic> response) {
    final blocks = <TextBlock>[];
    final fullTextAnnotation = response['fullTextAnnotation'];
    
    if (fullTextAnnotation == null) return blocks;

    final pages = fullTextAnnotation['pages'] as List? ?? [];
    
    for (final page in pages) {
      final pageBlocks = page['blocks'] as List? ?? [];
      
      for (final block in pageBlocks) {
        final paragraphs = block['paragraphs'] as List? ?? [];
        
        for (final paragraph in paragraphs) {
          final words = paragraph['words'] as List? ?? [];
          
          for (final word in words) {
            final symbols = word['symbols'] as List? ?? [];
            final text = symbols.map((s) => s['text'] ?? '').join('');
            
            if (text.trim().isEmpty) continue;
            
            final boundingBox = word['boundingBox'];
            if (boundingBox == null) continue;
            
            final vertices = boundingBox['vertices'] as List? ?? [];
            if (vertices.length < 4) continue;
            
            final x = (vertices[0]['x'] ?? 0) as int;
            final y = (vertices[0]['y'] ?? 0) as int;
            final x2 = (vertices[2]['x'] ?? 0) as int;
            final y2 = (vertices[2]['y'] ?? 0) as int;
            
            // Get confidence if available
            final confidence = (word['confidence'] as num?)?.toDouble() ?? 0.0;
            
            blocks.add(TextBlock(
              text: text,
              x: x,
              y: y,
              width: x2 - x,
              height: y2 - y,
              confidence: confidence,
            ));
          }
        }
      }
    }
    
    return blocks;
  }

  /// Detect tables based on header positions and text clustering
  List<DetectedTable> _detectTables(List<TextBlock> blocks) {
    final tables = <DetectedTable>[];
    
    // Find header keywords
    final headerKeywords = ['Item', 'Size', 'OPEN', 'SWING', 'CLOSE', 'Count'];
    final headerBlocks = <TextBlock>[];
    
    for (final block in blocks) {
      for (final keyword in headerKeywords) {
        if (block.text.toLowerCase() == keyword.toLowerCase()) {
          headerBlocks.add(block);
          break;
        }
      }
    }
    
    print('  Found ${headerBlocks.length} header blocks');
    
    // Sort by X position to find table boundaries
    headerBlocks.sort((a, b) => a.x.compareTo(b.x));
    
    // Find "COMPLETED WASTE" and "RAW WASTE" divider
    // This form has RAW WASTE starting around X=1350 based on typical layout
    final completedWasteHeaders = headerBlocks.where((h) => h.x < 1300).toList();
    final rawWasteHeaders = headerBlocks.where((h) => h.x >= 1300).toList();
    
    // Detect COMPLETED WASTE tables (2-column: Item + Count)
    // Find Item headers on left side
    final leftItemHeaders = completedWasteHeaders
        .where((h) => h.text.toLowerCase() == 'item')
        .toList();
    
    for (int i = 0; i < leftItemHeaders.length; i++) {
      final itemHeader = leftItemHeaders[i];
      final nextItemX = i + 1 < leftItemHeaders.length 
          ? leftItemHeaders[i + 1].x - 50
          : 1250;
      
      tables.add(DetectedTable(
        index: tables.length,
        name: 'Table_${tables.length + 1}_CompletedWaste',
        type: 'COMPLETED_WASTE_2COL',
        xStart: itemHeader.x - 50,
        xEnd: nextItemX,
        yStart: itemHeader.y,
        yEnd: _findTableBottom(blocks, itemHeader.x - 50, nextItemX, itemHeader.y),
        columnHeaders: ['ITEM', 'COUNT'],
        columnBoundaries: {
          'ITEM': ColumnBoundary(
            name: 'ITEM',
            headerX: itemHeader.x,
            xStart: itemHeader.x - 50,
            xEnd: itemHeader.x + 300,
          ),
          'COUNT': ColumnBoundary(
            name: 'COUNT',
            headerX: itemHeader.x + 350,
            xStart: itemHeader.x + 300,
            xEnd: nextItemX,
          ),
        },
      ));
    }
    
    // Detect RAW WASTE tables
    // Find the 5-column table (Item, Size, OPEN, SWING, CLOSE)
    final openHeader = rawWasteHeaders.where((h) => h.text == 'OPEN').firstOrNull;
    final swingHeader = rawWasteHeaders.where((h) => h.text == 'SWING').firstOrNull;
    final closeHeader = rawWasteHeaders.where((h) => h.text == 'CLOSE').firstOrNull;
    
    if (openHeader != null && swingHeader != null && closeHeader != null) {
      // This is the 5-column Raw Waste table
      final fiveColItemHeader = rawWasteHeaders
          .where((h) => h.text.toLowerCase() == 'item' && h.x < openHeader.x && h.x > 1300)
          .firstOrNull;
      
      if (fiveColItemHeader != null) {
        tables.add(DetectedTable(
          index: tables.length,
          name: 'Table_${tables.length + 1}_RawWaste_5Col',
          type: 'RAW_WASTE_5COL',
          xStart: fiveColItemHeader.x - 50,
          xEnd: closeHeader.x + 150,
          yStart: fiveColItemHeader.y,
          yEnd: _findTableBottom(blocks, fiveColItemHeader.x - 50, closeHeader.x + 150, fiveColItemHeader.y),
          columnHeaders: ['ITEM', 'SIZE', 'OPEN', 'SWING', 'CLOSE'],
          columnBoundaries: {
            'ITEM': ColumnBoundary(
              name: 'ITEM',
              headerX: fiveColItemHeader.x,
              xStart: fiveColItemHeader.x - 50,
              xEnd: fiveColItemHeader.x + 200,
            ),
            'SIZE': ColumnBoundary(
              name: 'SIZE',
              headerX: fiveColItemHeader.x + 220,
              xStart: fiveColItemHeader.x + 200,
              xEnd: openHeader.x - 20,
            ),
            'OPEN': ColumnBoundary(
              name: 'OPEN',
              headerX: openHeader.x,
              xStart: openHeader.x - 20,
              xEnd: swingHeader.x - 20,
            ),
            'SWING': ColumnBoundary(
              name: 'SWING',
              headerX: swingHeader.x,
              xStart: swingHeader.x - 20,
              xEnd: closeHeader.x - 20,
            ),
            'CLOSE': ColumnBoundary(
              name: 'CLOSE',
              headerX: closeHeader.x,
              xStart: closeHeader.x - 20,
              xEnd: closeHeader.x + 150,
            ),
          },
        ));
      }
    }
    
    // Find 3-column tables (Item, Size, Count) - there are usually 2 on the right
    final countHeaders = rawWasteHeaders
        .where((h) => h.text.toLowerCase() == 'count')
        .toList();
    
    for (final countHeader in countHeaders) {
      // Find the Item header that's closest to the left of this Count header
      final nearestItemHeader = rawWasteHeaders
          .where((h) => h.text.toLowerCase() == 'item' && h.x < countHeader.x && h.x > (closeHeader?.x ?? 2100))
          .fold<TextBlock?>(null, (prev, curr) {
            if (prev == null) return curr;
            return (countHeader.x - curr.x < countHeader.x - prev.x) ? curr : prev;
          });
      
      if (nearestItemHeader != null) {
        tables.add(DetectedTable(
          index: tables.length,
          name: 'Table_${tables.length + 1}_RawWaste_3Col',
          type: 'RAW_WASTE_3COL',
          xStart: nearestItemHeader.x - 30,
          xEnd: countHeader.x + 120,
          yStart: nearestItemHeader.y,
          yEnd: _findTableBottom(blocks, nearestItemHeader.x - 30, countHeader.x + 120, nearestItemHeader.y),
          columnHeaders: ['ITEM', 'SIZE', 'COUNT'],
          columnBoundaries: {
            'ITEM': ColumnBoundary(
              name: 'ITEM',
              headerX: nearestItemHeader.x,
              xStart: nearestItemHeader.x - 30,
              xEnd: nearestItemHeader.x + 180,
            ),
            'SIZE': ColumnBoundary(
              name: 'SIZE',
              headerX: nearestItemHeader.x + 200,
              xStart: nearestItemHeader.x + 180,
              xEnd: countHeader.x - 20,
            ),
            'COUNT': ColumnBoundary(
              name: 'COUNT',
              headerX: countHeader.x,
              xStart: countHeader.x - 20,
              xEnd: countHeader.x + 120,
            ),
          },
        ));
      }
    }
    
    return tables;
  }

  /// Find the bottom Y coordinate of a table
  int _findTableBottom(List<TextBlock> blocks, int xStart, int xEnd, int yStart) {
    int maxY = yStart + 100;
    
    for (final block in blocks) {
      if (block.x >= xStart && block.x <= xEnd && block.y > yStart) {
        if (block.bottom > maxY) {
          maxY = block.bottom;
        }
      }
    }
    
    return maxY + 20;
  }

  /// Create a grid of cells based on detected tables and row positions
  List<TableCell> _createCellGrid(List<DetectedTable> tables, List<TextBlock> blocks) {
    final allCells = <TableCell>[];
    
    for (final table in tables) {
      // Find row anchors (item names in the ITEM column)
      final itemBoundary = table.columnBoundaries['ITEM'];
      if (itemBoundary == null) continue;
      
      // Find text blocks in the ITEM column
      final itemBlocks = blocks.where((b) =>
        b.x >= itemBoundary.xStart &&
        b.x <= itemBoundary.xEnd &&
        b.y > table.yStart &&
        b.y < table.yEnd &&
        !b.isNumeric // Exclude numbers from item column
      ).toList();
      
      // Sort by Y to get row order
      itemBlocks.sort((a, b) => a.y.compareTo(b.y));
      
      // Group items that are on the same line (within 15px Y tolerance)
      final rowAnchors = <TextBlock>[];
      for (final block in itemBlocks) {
        final existingRow = rowAnchors.where((r) => (r.y - block.y).abs() < 15).firstOrNull;
        if (existingRow == null) {
          rowAnchors.add(block);
        }
      }
      
      print('  Table ${table.name}: Found ${rowAnchors.length} rows');
      
      // Create cells for each row and column
      for (int rowIdx = 0; rowIdx < rowAnchors.length; rowIdx++) {
        final anchor = rowAnchors[rowIdx];
        final rowY = anchor.y;
        final rowHeight = 40; // Typical row height
        
        // Create cell for each column (except ITEM which is the anchor)
        for (final entry in table.columnBoundaries.entries) {
          if (entry.key == 'ITEM') continue; // Skip item column
          
          final col = entry.value;
          allCells.add(TableCell(
            tableIndex: table.index,
            tableName: table.name,
            rowIndex: rowIdx,
            columnName: entry.key,
            x: col.xStart,
            y: rowY - 5,
            width: col.xEnd - col.xStart,
            height: rowHeight,
            linkedItemName: anchor.text,
          ));
        }
        
        // Add to table's cell list
        table.cells.addAll(allCells.where((c) => 
          c.tableIndex == table.index && c.rowIndex == rowIdx
        ));
      }
    }
    
    return allCells;
  }

  /// Link cells to detected text blocks
  void _linkCellsToText(List<TableCell> cells, List<TextBlock> blocks) {
    final numberBlocks = blocks.where((b) => b.isNumeric || b.isArithmetic).toList();
    
    int linked = 0;
    for (final cell in cells) {
      // Find number blocks within this cell's bounds
      final matchingBlocks = numberBlocks.where((b) =>
        b.centerX >= cell.x &&
        b.centerX <= cell.x + cell.width &&
        b.centerY >= cell.y &&
        b.centerY <= cell.y + cell.height
      ).toList();
      
      if (matchingBlocks.isNotEmpty) {
        // Take the first matching block (or could combine if multiple)
        cell.detectedText = matchingBlocks.first.text;
        linked++;
      } else {
        // Try proximity matching for numbers close to cell center
        final nearbyBlocks = numberBlocks.where((b) {
          final dx = (b.centerX - cell.centerX).abs();
          final dy = (b.centerY - cell.centerY).abs();
          return dx < 60 && dy < 25;
        }).toList();
        
        if (nearbyBlocks.isNotEmpty) {
          cell.detectedText = nearbyBlocks.first.text;
          cell.needsReview = true; // Flag for review since it's proximity-matched
          linked++;
        }
      }
    }
    
    print('  Linked $linked / ${cells.length} cells to detected text');
  }

  /// Generate debug image with bounding boxes drawn
  Future<String> _generateDebugImage(
    String imagePath,
    List<TextBlock> blocks,
    List<DetectedTable> tables,
    List<TableCell> cells,
  ) async {
    final imageBytes = await File(imagePath).readAsBytes();
    final image = img.decodeImage(imageBytes);
    
    if (image == null) {
      throw Exception('Failed to decode image');
    }
    
    // Colors for different elements
    final textBlockColor = img.ColorRgba8(0, 255, 0, 180); // Green for text
    final numberColor = img.ColorRgba8(255, 0, 0, 200); // Red for numbers
    final tableColor = img.ColorRgba8(0, 0, 255, 150); // Blue for tables
    final cellColor = img.ColorRgba8(255, 165, 0, 180); // Orange for cells
    final linkedCellColor = img.ColorRgba8(0, 255, 255, 200); // Cyan for linked cells
    
    // Draw table boundaries
    for (final table in tables) {
      _drawRect(image, table.xStart, table.yStart, 
                table.xEnd - table.xStart, table.yEnd - table.yStart, 
                tableColor, thickness: 3);
    }
    
    // Draw cells
    for (final cell in cells) {
      final color = cell.detectedText != null ? linkedCellColor : cellColor;
      _drawRect(image, cell.x, cell.y, cell.width, cell.height, color, thickness: 2);
    }
    
    // Draw text blocks
    for (final block in blocks) {
      final color = block.isNumeric || block.isArithmetic ? numberColor : textBlockColor;
      _drawRect(image, block.x, block.y, block.width, block.height, color, thickness: 1);
    }
    
    // Save debug image
    final directory = await getTemporaryDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final debugPath = '${directory.path}/ocr_debug_$timestamp.png';
    
    final pngBytes = img.encodePng(image);
    await File(debugPath).writeAsBytes(pngBytes);
    
    return debugPath;
  }

  /// Draw a rectangle on the image
  void _drawRect(img.Image image, int x, int y, int width, int height, 
                 img.Color color, {int thickness = 1}) {
    // Clamp values to image bounds
    x = x.clamp(0, image.width - 1);
    y = y.clamp(0, image.height - 1);
    final x2 = (x + width).clamp(0, image.width - 1);
    final y2 = (y + height).clamp(0, image.height - 1);
    
    // Draw top and bottom edges
    for (int t = 0; t < thickness; t++) {
      for (int px = x; px <= x2; px++) {
        if (y + t < image.height) image.setPixel(px, y + t, color);
        if (y2 - t >= 0) image.setPixel(px, y2 - t, color);
      }
    }
    
    // Draw left and right edges
    for (int t = 0; t < thickness; t++) {
      for (int py = y; py <= y2; py++) {
        if (x + t < image.width) image.setPixel(x + t, py, color);
        if (x2 - t >= 0) image.setPixel(x2 - t, py, color);
      }
    }
  }

  /// Crop a single cell from the original image
  Future<Uint8List> cropCell(String imagePath, TableCell cell, {int padding = 5}) async {
    final imageBytes = await File(imagePath).readAsBytes();
    final image = img.decodeImage(imageBytes);
    
    if (image == null) {
      throw Exception('Failed to decode image');
    }
    
    // Calculate crop bounds with padding
    final x = (cell.x - padding).clamp(0, image.width - 1);
    final y = (cell.y - padding).clamp(0, image.height - 1);
    final w = (cell.width + padding * 2).clamp(1, image.width - x);
    final h = (cell.height + padding * 2).clamp(1, image.height - y);
    
    final cropped = img.copyCrop(image, x: x, y: y, width: w, height: h);
    
    return Uint8List.fromList(img.encodePng(cropped));
  }

  /// Crop all cells and save them to a directory (for testing)
  Future<String> cropAllCells(String imagePath, List<TableCell> cells) async {
    final directory = await getTemporaryDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final cellsDir = Directory('${directory.path}/cells_$timestamp');
    await cellsDir.create();
    
    for (int i = 0; i < cells.length; i++) {
      final cell = cells[i];
      final cellBytes = await cropCell(imagePath, cell);
      final filename = '${cell.tableName}_row${cell.rowIndex}_${cell.columnName}.png';
      await File('${cellsDir.path}/$filename').writeAsBytes(cellBytes);
    }
    
    print('✓ Cropped ${cells.length} cells to: ${cellsDir.path}');
    return cellsDir.path;
  }
}

/// Extension for easier null checking
extension FirstOrNullExtension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
