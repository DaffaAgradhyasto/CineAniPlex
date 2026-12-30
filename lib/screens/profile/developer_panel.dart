import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../data/account/account.dart';
import '../../data/account/roles.dart';
import '../../data/net.dart';
import '../../widgets/common.dart';

/// Opens the in-app Developer Control Center (available only to Developer / Admin roles).
Future<void> openDeveloperPanel(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => const DeveloperPanelPage()),
  );
}

class DeveloperPanelPage extends StatefulWidget {
  const DeveloperPanelPage({super.key});

  @override
  State<DeveloperPanelPage> createState() => _DeveloperPanelPageState();
}

class _DeveloperPanelPageState extends State<DeveloperPanelPage> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _users = const [];
  List<Map<String, dynamic>> _rooms = const [];
  int _devicesCount = 0;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${Account.pb.authStore.token}',
      };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await netClient
          .get(Uri.parse('$accountServer/api/super-admin/overview'), headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        setState(() => _error = 'Access denied or server error (${res.statusCode}).');
        return;
      }
      final j = json.decode(res.body) as Map<String, dynamic>;
      setState(() {
        _users = ((j['users'] as List?) ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _rooms = ((j['rooms'] as List?) ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _devicesCount = ((j['devices'] as List?) ?? const []).length;
      });
    } catch (_) {
      setState(() => _error = "Couldn't reach the server.");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _closeRoom(String code) async {
    try {
      await netClient.post(
        Uri.parse('$accountServer/api/super-admin/room-close'),
        headers: _headers,
        body: json.encode({'code': code}),
      );
      if (mounted) {
        showToast(context, Text('Closed room $code'), icon: Icons.check_circle_rounded);
      }
      await _load();
    } catch (_) {}
  }

  Future<void> _backupNow() async {
    try {
      final res = await netClient.post(Uri.parse('$accountServer/api/super-admin/backup'), headers: _headers);
      if (mounted) {
        showToast(
          context,
          Text(res.statusCode == 200 ? 'Cloud backup saved!' : 'Backup failed (${res.statusCode})', style: const TextStyle(fontSize: 13)),
          icon: res.statusCode == 200 ? Icons.cloud_done_rounded : Icons.error_outline_rounded,
        );
      }
    } catch (_) {}
  }

  Future<void> _editUser(Map<String, dynamic> u) async {
    final userId = '${u['id']}';
    var primary = '${u['primary_role'] ?? 'member'}';
    final selected = <String>{
      for (final r in (u['roles'] as List?) ?? const []) '$r',
    };
    var premForever = ((u['premium_until'] as num?)?.toInt() ?? 0) > DateTime.now().millisecondsSinceEpoch;
    var ageDays = (u['age_override_days'] as num?)?.toInt() ?? 0;
    var banned = (u['party_banned'] as num?)?.toInt() == 1;
    var query = '';

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final filtered = CineRoles.all.where((r) {
            final q = query.trim().toLowerCase();
            return q.isEmpty || r.id.contains(q) || r.label.toLowerCase().contains(q) || r.category.contains(q);
          }).toList();
          return AlertDialog(
            backgroundColor: CineAniPlexColors.surfaceHi,
            title: Text('@${u['username']}', style: const TextStyle(fontWeight: FontWeight.w800)),
            content: SizedBox(
              width: 460,
              height: 460,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Unlimited Premium (10 years)'),
                    value: premForever,
                    onChanged: (v) => set(() => premForever = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Unlock Party & Lounges Now (bypass 7-day wait)'),
                    value: ageDays >= 7,
                    onChanged: (v) => set(() => ageDays = v ? 365 : 0),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Party Banned'),
                    value: banned,
                    onChanged: (v) => set(() => banned = v),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'Search 110 roles (developer, vip, admin…)',
                      prefixIcon: Icon(Icons.search_rounded),
                      isDense: true,
                    ),
                    onChanged: (v) => set(() => query = v),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final r = filtered[i];
                        final has = selected.contains(r.id);
                        final isPrim = primary == r.id;
                        return ListTile(
                          dense: true,
                          leading: CircleAvatar(radius: 6, backgroundColor: r.color),
                          title: Text(r.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                          subtitle: Text('${r.category} · rank ${r.rank}', style: TextStyle(fontSize: 11, color: CineAniPlexColors.textDim)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Checkbox(
                                value: has,
                                onChanged: (v) => set(() {
                                  if (v == true) {
                                    selected.add(r.id);
                                  } else {
                                    selected.remove(r.id);
                                  }
                                }),
                              ),
                              IconButton(
                                tooltip: 'Set as primary badge',
                                icon: Icon(isPrim ? Icons.star_rounded : Icons.star_outline_rounded, color: isPrim ? const Color(0xFFFF2E43) : CineAniPlexColors.textDim),
                                onPressed: () => set(() {
                                  primary = r.id;
                                  selected.add(r.id);
                                }),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Save Access'),
              ),
            ],
          );
        },
      ),
    );

    if (saved != true) return;
    final res = await netClient.post(
      Uri.parse('$accountServer/api/super-admin/user-role'),
      headers: _headers,
      body: json.encode({
        'userId': userId,
        'primaryRole': primary,
        'roles': selected.toList(),
        'premiumUntil': premForever ? DateTime.now().add(const Duration(days: 3650)).millisecondsSinceEpoch : 0,
        'ageOverrideDays': ageDays,
        'partyBanned': banned,
      }),
    );
    if (mounted) {
      showToast(
        context,
        Text(res.statusCode == 200 ? 'Updated @${u['username']}' : 'Failed (${res.statusCode})', style: const TextStyle(fontSize: 13)),
        icon: res.statusCode == 200 ? Icons.check_circle_rounded : Icons.error_outline_rounded,
      );
    }
    if (res.statusCode == 200) {
      await Account.refresh();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CineAniPlexColors.bg,
      appBar: AppBar(
        backgroundColor: CineAniPlexColors.bg,
        title: const Text('Developer Control Center', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(tooltip: 'Backup D1', onPressed: _backupNow, icon: const Icon(Icons.cloud_upload_outlined)),
          IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Color(0xFFFF8A8C))))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _StatChip('Users', '${_users.length}'),
                        _StatChip('Active Rooms', '${_rooms.length}'),
                        _StatChip('Devices', '$_devicesCount'),
                        _StatChip('Roles Catalog', '${CineRoles.all.length}'),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const Text('Active Party Rooms', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    if (_rooms.isEmpty)
                      Text('No active rooms right now.', style: TextStyle(color: CineAniPlexColors.textDim))
                    else
                      for (final r in _rooms)
                        Card(
                          color: CineAniPlexColors.surfaceHi,
                          child: ListTile(
                            title: Text('${r['title']} (${r['code']})', style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('Host: ${r['host_name']} · ${r['members_count'] ?? 1} online'),
                            trailing: TextButton(
                              onPressed: () => _closeRoom('${r['code']}'),
                              child: const Text('Close', style: TextStyle(color: Color(0xFFFF6B7A))),
                            ),
                          ),
                        ),
                    const SizedBox(height: 20),
                    const Text('Accounts & 110-Role Access', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    for (final u in _users)
                      Card(
                        color: CineAniPlexColors.surfaceHi,
                        child: ListTile(
                          title: Row(
                            children: [
                              Flexible(child: Text('@${u['username']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800))),
                              const SizedBox(width: 8),
                              Builder(builder: (_) {
                                final rd = CineRoles.byId('${u['primary_role'] ?? 'member'}');
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(99),
                                    border: Border.all(color: rd?.color ?? Colors.white24),
                                  ),
                                  child: Text(
                                    (rd?.label ?? '${u['primary_role'] ?? 'member'}').toUpperCase(),
                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: rd?.color ?? Colors.white70),
                                  ),
                                );
                              }),
                            ],
                          ),
                          subtitle: Text('${u['email']}', style: TextStyle(color: CineAniPlexColors.textDim)),
                          trailing: FilledButton.tonal(
                            onPressed: () => _editUser(u),
                            child: const Text('Manage'),
                          ),
                        ),
                      ),
                  ],
                ),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: CineAniPlexColors.surfaceHi,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: CineAniPlexColors.textDim)),
            const SizedBox(height: 2),
            Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          ],
        ),
      );
}
