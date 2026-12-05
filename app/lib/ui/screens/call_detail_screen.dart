import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:clay_containers/clay_containers.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/sync_service.dart';
import '../../core/settings.dart';
import '../../core/image_upload_service.dart';
import '../../models/call.dart';
import 'customer_profile_screen.dart';
import 'confirm_screen.dart';
import '../widgets/taken_items_section.dart';

class CallDetailScreen extends ConsumerStatefulWidget {
  final String callId;

  const CallDetailScreen({super.key, required this.callId});

  @override
  ConsumerState<CallDetailScreen> createState() => _CallDetailScreenState();
}

class _CallDetailScreenState extends ConsumerState<CallDetailScreen> {
  Call? _call;
  bool _loading = true;
  bool _isUploading = false;
  final _noteCtrl = TextEditingController();
  StreamSubscription<Call?>? _callSub;
  late final Stream<List<CallImage>> _imagesStream;

  @override
  void initState() {
    super.initState();
    _imagesStream = ref.read(imageUploadServiceProvider).streamCallImages(widget.callId);
    _loadDetail();
  }

  @override
  void dispose() {
    _callSub?.cancel();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDetail() async {
    final syncService = ref.read(syncServiceProvider);
    _callSub = syncService.streamCallDetail(widget.callId).listen((call) {
      if (mounted) {
        setState(() {
          _call = call;
          _loading = false;
        });
      }
    });
  }

  Future<void> _addUpdate(String? statusChange) async {
    if (_noteCtrl.text.isEmpty && statusChange == null) return;

    final syncService = ref.read(syncServiceProvider);
    final noteText = _noteCtrl.text;
    final payload = {
      'note': noteText.isNotEmpty ? noteText : 'Status updated to $statusChange',
    };
    if (statusChange != null) {
      payload['status'] = statusChange;
    }

    final updated = await syncService.updateCall(widget.callId, payload);
    if (updated != null) {
      _noteCtrl.clear();
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save update. Please try again.')),
      );
    }
  }

  Future<void> _reassignTechnician(String? techName) async {
    if (techName == null || techName == _call?.technicianAssigned) return;
    
    final syncService = ref.read(syncServiceProvider);
    final payload = {
      'note': 'Re-assigned to $techName',
      'technician_assigned': techName,
    };
    
    await syncService.updateCall(widget.callId, payload);
  }

  Widget _statusButton(String label, Color color) {
    return Expanded(
      child: GestureDetector(
        onTap: () => _addUpdate(label),
        child: ClayContainer(
          color: color,
          height: 60,
          borderRadius: 16,
          depth: 15,
          child: Center(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _shareToWhatsApp() async {
    final phone = _call?.customer?.phone;
    if (phone == null || phone.isEmpty) return;
    
    // Clean phone number (remove non-digits, possibly keeping + for country code if we want, but let's just use it directly)
    final cleanPhone = phone.replaceAll(RegExp(r'[^\d+]'), '');
    
    final tech = _call?.technicianAssigned ?? 'one of our technicians';
    final problem = _call?.problemDescription ?? 'your inquiry';
    
    final text = 'Hello ${_call?.customer?.name ?? ''}, your inquiry regarding "$problem" has been registered. $tech will be assigned shortly.';
    final encodedText = Uri.encodeComponent(text);
    
    final url = Uri.parse('https://wa.me/$cleanPhone?text=$encodedText');
    
    try {
      final launched = await launchUrl(url, mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('WhatsApp not installed or could not be opened.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open WhatsApp.')));
      }
    }
  }

  Future<void> _pickAndUploadImage() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: ImageSource.camera, imageQuality: 70, maxWidth: 1280);
    
    if (pickedFile != null) {
      setState(() => _isUploading = true);
      try {
        final uploadService = ref.read(imageUploadServiceProvider);
        await uploadService.uploadImage(widget.callId, pickedFile);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload failed: $e')));
        }
      } finally {
        if (mounted) setState(() => _isUploading = false);
      }
    }
  }

  void _showFullScreenImage(String base64Data) {
    final bytes = base64Decode(base64Data);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          iconTheme: const IconThemeData(color: Colors.white),
        ),
        body: Center(
          child: InteractiveViewer(
            child: Image.memory(bytes),
          ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_call == null) return const Scaffold(body: Center(child: Text('Call not found or pending sync')));

    final role = ref.watch(roleProvider);
    final baseColor = Theme.of(context).scaffoldBackgroundColor;
    final techsAsync = ref.watch(techniciansProvider);
    final techs = techsAsync.value ?? [];
    final techNames = techs
        .map((t) => t['name']?.toString() ?? '')
        .where((name) => name.isNotEmpty)
        .toList();
    
    final availableTechs = List<String>.from(techNames);
    if (_call!.technicianAssigned != null && _call!.technicianAssigned!.isNotEmpty && !availableTechs.contains(_call!.technicianAssigned)) {
      availableTechs.add(_call!.technicianAssigned!);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('Call #${_call!.id}', style: const TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          if (role == 'admin') ...[
            IconButton(
              icon: const Icon(Icons.edit, color: Colors.blue),
              onPressed: () {
                final callData = {
                  'customer_name': _call!.customer?.name,
                  'phone_number': _call!.customer?.phone,
                  'call_type': _call!.callType,
                  'priority': _call!.priority,
                  'problem_description': _call!.problemDescription,
                  'technician_assigned': _call!.technicianAssigned,
                };
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => ConfirmScreen(initialData: callData, callId: _call!.id)),
                );
              },
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Delete Call?'),
                  content: const Text('Are you sure you want to delete this call?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, true), 
                      child: const Text('Delete', style: TextStyle(color: Colors.red))
                    ),
                  ],
                ),
              );

              if (confirm == true) {
                final syncService = ref.read(syncServiceProvider);
                await syncService.deleteCall(widget.callId);
                if (context.mounted) Navigator.pop(context);
              }
            },
          ),
          ],
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Info
            GestureDetector(
              onTap: () {
                if (_call?.customer != null) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => CustomerProfileScreen(customer: _call!.customer!)),
                  );
                }
              },
              child: ClayContainer(
                color: baseColor,
                borderRadius: 16,
                depth: 20,
                child: Padding(
                  padding: const EdgeInsets.all(20.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(_call!.customer?.name ?? 'Unknown', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                          ),
                          const Icon(Icons.arrow_forward_ios, size: 16, color: Colors.black54),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(_call!.customer?.phone ?? ''),
                          if (role == 'admin' && (_call!.customer?.phone.isNotEmpty ?? false))
                            GestureDetector(
                              onTap: _shareToWhatsApp,
                              child: ClayContainer(
                                color: const Color(0xFF25D366), // WhatsApp Green
                                borderRadius: 10,
                                depth: 10,
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.chat, size: 16, color: Colors.white),
                                      SizedBox(width: 4),
                                      Text('WhatsApp', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                ),
                              ),
                            )
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text('Problem: ${_call!.problemDescription}', style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      Text('Status: ${_call!.status} | Priority: ${_call!.priority}'),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 32),
            
            // Fast Status Actions
            const Text('Update Status', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 16),
            Row(
              children: [
                _statusButton('In Progress', Colors.blue),
                const SizedBox(width: 16),
                _statusButton('Wait Parts', Colors.orange),
                const SizedBox(width: 16),
                _statusButton('Resolved', Colors.green),
              ],
            ),
            const SizedBox(height: 32),
            
            if (role == 'admin') ...[
              // Re-assign Technician
              const Text('Assign Technician', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 16),
              ClayContainer(
                color: baseColor,
                borderRadius: 12,
                depth: 15,
                emboss: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: (_call!.technicianAssigned != null && _call!.technicianAssigned!.isNotEmpty) ? _call!.technicianAssigned : null,
                      hint: const Text('Unassigned'),
                      items: [
                        const DropdownMenuItem<String>(value: null, child: Text('Unassigned')),
                        ...availableTechs.map((t) => DropdownMenuItem(value: t, child: Text(t)))
                      ],
                      onChanged: (v) => _reassignTechnician(v),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 32),
            ],
            
            // Note Input
            Row(
              children: [
                Expanded(
                  child: ClayContainer(
                    color: baseColor,
                    borderRadius: 12,
                    depth: 15,
                    emboss: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16.0),
                      child: TextField(
                        controller: _noteCtrl,
                        decoration: const InputDecoration(
                          hintText: 'Add a note...',
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                GestureDetector(
                  onTap: () => _addUpdate(null),
                  child: ClayContainer(
                    color: const Color(0xFF4285F4),
                    height: 50,
                    width: 50,
                    borderRadius: 25,
                    depth: 15,
                    child: const Icon(Icons.send, color: Colors.white),
                  ),
                ),
              ],
            ),
            
            const SizedBox(height: 32),
            
            // Items Taken for Servicing Section
            TakenItemsSection(callId: widget.callId),

            const SizedBox(height: 32),
            
            // Photos Section
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Photos', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                GestureDetector(
                  onTap: _isUploading ? null : _pickAndUploadImage,
                  child: ClayContainer(
                    color: baseColor,
                    height: 40,
                    width: 40,
                    borderRadius: 20,
                    depth: 10,
                    child: _isUploading
                        ? const Padding(
                            padding: EdgeInsets.all(8.0),
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.camera_alt, color: Colors.blue, size: 20),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            StreamBuilder<List<CallImage>>(
              stream: _imagesStream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                final images = snapshot.data ?? [];
                if (images.isEmpty) {
                  return const Text('No photos attached.', style: TextStyle(color: Colors.grey));
                }
                
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                    childAspectRatio: 0.8,
                  ),
                  itemCount: images.length,
                  itemBuilder: (context, index) {
                    final img = images[index];
                    final imageBytes = base64Decode(img.base64Data);
                    return GestureDetector(
                      onTap: () => _showFullScreenImage(img.base64Data),
                      child: ClayContainer(
                        color: baseColor,
                        borderRadius: 12,
                        depth: 10,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.memory(
                                imageBytes,
                                fit: BoxFit.cover,
                              ),
                              Positioned(
                                bottom: 0,
                                left: 0,
                                right: 0,
                                child: Container(
                                  color: Colors.black54,
                                  padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        img.uploadedBy,
                                        style: const TextStyle(color: Colors.white, fontSize: 10, overflow: TextOverflow.ellipsis),
                                      ),
                                      Text(
                                        '${img.uploadedAt.day}/${img.uploadedAt.month}/${img.uploadedAt.year}',
                                        style: const TextStyle(color: Colors.white70, fontSize: 10),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (role == 'admin')
                                Positioned(
                                  top: 4,
                                  right: 4,
                                  child: GestureDetector(
                                    onTap: () async {
                                      final confirm = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: const Text('Delete Photo?'),
                                          content: const Text('Are you sure you want to delete this photo?'),
                                          actions: [
                                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                            TextButton(
                                              onPressed: () => Navigator.pop(ctx, true), 
                                              child: const Text('Delete', style: TextStyle(color: Colors.red))
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirm == true) {
                                        try {
                                          await ref.read(imageUploadServiceProvider).deleteImage(widget.callId, img);
                                        } catch (e) {
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Delete failed: $e')));
                                          }
                                        }
                                      }
                                    },
                                    child: Container(
                                      decoration: const BoxDecoration(
                                        color: Colors.black54,
                                        shape: BoxShape.circle,
                                      ),
                                      padding: const EdgeInsets.all(4),
                                      child: const Icon(Icons.close, color: Colors.white, size: 16),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),

            const SizedBox(height: 32),
            const Text('Timeline', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 16),
            if (_call!.updates != null)
              ..._call!.updates!.map((u) => Padding(
                padding: const EdgeInsets.only(bottom: 12.0),
                child: ClayContainer(
                  color: baseColor,
                  borderRadius: 12,
                  depth: 10,
                  child: ListTile(
                    title: Text(u.note, style: const TextStyle(fontWeight: FontWeight.w500)),
                    subtitle: Text(u.timestamp ?? '', style: const TextStyle(fontSize: 12)),
                    trailing: u.statusChange != null ? ClayContainer(
                      color: Colors.blueAccent,
                      borderRadius: 8,
                      depth: 5,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Text(u.statusChange!, style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                    ) : null,
                  ),
                ),
              )),
              
            if (_call!.customer?.pastCalls != null && _call!.customer!.pastCalls!.isNotEmpty) ...[
              const SizedBox(height: 32),
              ClayContainer(
                color: baseColor,
                borderRadius: 16,
                depth: 15,
                child: ExpansionTile(
                  title: const Text('Past Calls from Customer', style: TextStyle(fontWeight: FontWeight.bold)),
                  children: _call!.customer!.pastCalls!.map((c) => ListTile(
                    title: Text(c['problem_description'] ?? ''),
                    subtitle: Text(c['status'] ?? ''),
                  )).toList(),
                ),
              )
            ]
          ],
        ),
      ),
    );
  }
}
