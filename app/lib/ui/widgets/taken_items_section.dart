import 'dart:convert';
import 'dart:io';
import 'package:clay_containers/clay_containers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/taken_items_service.dart';
import '../../models/taken_item.dart';

class TakenItemsSection extends ConsumerStatefulWidget {
  final String callId;

  const TakenItemsSection({super.key, required this.callId});

  @override
  ConsumerState<TakenItemsSection> createState() => _TakenItemsSectionState();
}

class _TakenItemsSectionState extends ConsumerState<TakenItemsSection> {
  static const List<String> _quickItems = [
    'CCTV Camera',
    'DVR / NVR',
    'Power Supply',
    'Hard Drive',
    'Router / Switch',
    'Monitor',
  ];

  late final Stream<List<TakenItem>> _itemsStream;

  @override
  void initState() {
    super.initState();
    _itemsStream = ref.read(takenItemsServiceProvider).streamTakenItems(widget.callId);
  }

  String _formatDate(DateTime dt) {
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  void _showFullScreenItemImage(TakenItem item) {
    final bytes = base64Decode(item.imageData);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          iconTheme: const IconThemeData(color: Colors.white),
          title: Text(
            '${item.quantity}x ${item.itemName}',
            style: const TextStyle(color: Colors.white, fontSize: 16),
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: Center(
                child: InteractiveViewer(
                  child: Image.memory(bytes),
                ),
              ),
            ),
            Container(
              width: double.infinity,
              color: Colors.black87,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.notes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        item.notes,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                      ),
                    ),
                  Text(
                    'Taken by ${item.takenBy} on ${_formatDate(item.takenAt)}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  if (item.isReturned && item.returnedAt != null)
                    Text(
                      'Returned by ${item.returnedBy ?? 'Unknown'} on ${_formatDate(item.returnedAt!)}',
                      style: const TextStyle(color: Colors.greenAccent, fontSize: 12),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ));
  }

  Future<void> _showAddTakenItemSheet() async {
    final itemNameCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final picker = ImagePicker();
    XFile? selectedImage;
    int quantity = 1;
    bool isSaving = false;
    String? validationError;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Future<void> pickPhoto(ImageSource source) async {
              try {
                final picked = await picker.pickImage(
                  source: source,
                  imageQuality: 70,
                  maxWidth: 1280,
                );
                if (picked != null) {
                  setSheetState(() {
                    selectedImage = picked;
                  });
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not pick image: $e')),
                  );
                }
              }
            }

            Future<void> saveItem() async {
              final name = itemNameCtrl.text.trim();
              if (name.isEmpty) {
                setSheetState(() {
                  validationError = 'Please enter the item name (e.g., CCTV Camera).';
                });
                return;
              }

              setSheetState(() {
                isSaving = true;
                validationError = null;
              });

              try {
                await ref.read(takenItemsServiceProvider).addTakenItem(
                      callId: widget.callId,
                      itemName: name,
                      quantity: quantity,
                      notes: notesCtrl.text,
                      imageFile: selectedImage,
                    );
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Added ${quantity}x $name to items taken')),
                  );
                }
              } catch (e) {
                setSheetState(() => isSaving = false);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Failed to save item: $e')),
                  );
                }
              }
            }

            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Add Item Taken for Servicing',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: isSaving ? null : () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Photo preview or picker buttons
                    if (selectedImage != null)
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.file(
                              File(selectedImage!.path),
                              height: 170,
                              width: double.infinity,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            top: 8,
                            right: 8,
                            child: GestureDetector(
                              onTap: isSaving
                                  ? null
                                  : () => setSheetState(() => selectedImage = null),
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: const BoxDecoration(
                                  color: Colors.black54,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.close, color: Colors.white, size: 18),
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.grey.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.grey.withValues(alpha: 0.25)),
                        ),
                        child: Column(
                          children: [
                            const Icon(Icons.camera_enhance_outlined, size: 32, color: Colors.blueGrey),
                            const SizedBox(height: 6),
                            const Text(
                              'Take or upload a photo of the item',
                              style: TextStyle(color: Colors.black54, fontSize: 13),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: isSaving ? null : () => pickPhoto(ImageSource.camera),
                                    icon: const Icon(Icons.camera_alt, size: 18),
                                    label: const Text('Camera'),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: isSaving ? null : () => pickPhoto(ImageSource.gallery),
                                    icon: const Icon(Icons.photo_library, size: 18),
                                    label: const Text('Gallery'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                    const SizedBox(height: 16),

                    // Quick item chips
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _quickItems.map((label) {
                        return ActionChip(
                          label: Text(label, style: const TextStyle(fontSize: 12)),
                          onPressed: isSaving
                              ? null
                              : () {
                                  itemNameCtrl.text = label;
                                  setSheetState(() => validationError = null);
                                },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),

                    TextField(
                      controller: itemNameCtrl,
                      enabled: !isSaving,
                      textCapitalization: TextCapitalization.words,
                      decoration: InputDecoration(
                        labelText: 'Item Name *',
                        hintText: 'e.g., CCTV Camera, 4CH DVR',
                        errorText: validationError,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onChanged: (_) {
                        if (validationError != null) {
                          setSheetState(() => validationError = null);
                        }
                      },
                    ),
                    const SizedBox(height: 12),

                    // Quantity row
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Quantity', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                        Row(
                          children: [
                            IconButton(
                              onPressed: (!isSaving && quantity > 1)
                                  ? () => setSheetState(() => quantity--)
                                  : null,
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                            Text(
                              '$quantity',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            IconButton(
                              onPressed: isSaving
                                  ? null
                                  : () => setSheetState(() => quantity++),
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    TextField(
                      controller: notesCtrl,
                      enabled: !isSaving,
                      maxLines: 2,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: 'Notes / Condition (Optional)',
                        hintText: 'e.g., Broken lens, serial #, no adapter',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                    const SizedBox(height: 20),

                    ElevatedButton.icon(
                      onPressed: isSaving ? null : saveItem,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF4285F4),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.check),
                      label: Text(
                        isSaving ? 'Saving...' : 'Save Item Taken',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    itemNameCtrl.dispose();
    notesCtrl.dispose();
  }

  Future<void> _confirmDelete(TakenItem item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Item?'),
        content: Text('Remove "${item.quantity}x ${item.itemName}" from the taken items list?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await ref.read(takenItemsServiceProvider).deleteTakenItem(widget.callId, item);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to remove item: $e')),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final baseColor = Theme.of(context).scaffoldBackgroundColor;

    return StreamBuilder<List<TakenItem>>(
      stream: _itemsStream,
      builder: (context, snapshot) {
        final items = snapshot.data ?? [];
        final pendingCount = items.where((i) => !i.isReturned).length;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      const Flexible(
                        child: Text(
                          'Items Taken for Servicing',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                      ),
                      if (items.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: pendingCount > 0
                                ? Colors.orange.withValues(alpha: 0.15)
                                : Colors.green.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            pendingCount > 0 ? '$pendingCount pending' : 'All returned',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: pendingCount > 0 ? Colors.orange[800] : Colors.green[700],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: _showAddTakenItemSheet,
                  child: const ClayContainer(
                    color: Color(0xFF4285F4),
                    borderRadius: 12,
                    depth: 10,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_a_photo, color: Colors.white, size: 16),
                          SizedBox(width: 6),
                          Text(
                            'Add Item',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (snapshot.connectionState == ConnectionState.waiting)
              const Center(child: CircularProgressIndicator())
            else if (items.isEmpty)
              const Text(
                'No items taken from customer for servicing.',
                style: TextStyle(color: Colors.grey),
              )
            else
              ...items.map((item) => _buildItemCard(item, baseColor)),
          ],
        );
      },
    );
  }

  Widget _buildItemCard(TakenItem item, Color baseColor) {
    final hasPhoto = item.imageData.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14.0),
      child: ClayContainer(
        color: baseColor,
        borderRadius: 14,
        depth: 10,
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: hasPhoto ? () => _showFullScreenItemImage(item) : null,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 72,
                        height: 72,
                        color: Colors.grey.withValues(alpha: 0.15),
                        child: hasPhoto
                            ? Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.memory(
                                    base64Decode(item.imageData),
                                    fit: BoxFit.cover,
                                  ),
                                  Positioned(
                                    bottom: 4,
                                    right: 4,
                                    child: Container(
                                      padding: const EdgeInsets.all(2),
                                      decoration: const BoxDecoration(
                                        color: Colors.black54,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(Icons.zoom_in, color: Colors.white, size: 14),
                                    ),
                                  ),
                                ],
                              )
                            : const Icon(Icons.inventory_2_outlined, color: Colors.blueGrey, size: 30),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                '${item.quantity}x ${item.itemName}',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  decoration: item.isReturned ? TextDecoration.lineThrough : null,
                                  color: item.isReturned ? Colors.grey : Colors.black87,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: item.isReturned
                                    ? Colors.green.withValues(alpha: 0.15)
                                    : Colors.deepOrange.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                item.isReturned ? 'Returned' : 'Taken',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: item.isReturned ? Colors.green[700] : Colors.deepOrange[700],
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (item.notes.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            item.notes,
                            style: const TextStyle(fontSize: 13, color: Colors.black54),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          'Taken by ${item.takenBy} • ${_formatDate(item.takenAt)}',
                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                        if (item.isReturned && item.returnedAt != null)
                          Text(
                            'Returned by ${item.returnedBy ?? 'Unknown'} • ${_formatDate(item.returnedAt!)}',
                            style: TextStyle(fontSize: 11, color: Colors.green[700]),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await ref
                            .read(takenItemsServiceProvider)
                            .toggleReturnStatus(widget.callId, item);
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Failed to update item: $e')),
                          );
                        }
                      }
                    },
                    icon: Icon(
                      item.isReturned ? Icons.undo : Icons.assignment_return_outlined,
                      size: 16,
                      color: item.isReturned ? Colors.orange[700] : Colors.green[700],
                    ),
                    label: Text(
                      item.isReturned ? 'Mark as Taken' : 'Mark Returned',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: item.isReturned ? Colors.orange[700] : Colors.green[700],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                    tooltip: 'Remove item',
                    onPressed: () => _confirmDelete(item),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
