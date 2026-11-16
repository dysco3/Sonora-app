import 'package:flutter/material.dart';

import '../services/backup_files.dart';
import '../services/encrypted_backup.dart';
import '../services/library.dart';

class BackupSettings extends StatefulWidget {
  const BackupSettings({
    super.key,
    required this.library,
    this.files = const BackupFiles(),
    this.onSettingsRestored,
  });
  final Library library;
  final BackupFiles files;
  final Future<void> Function()? onSettingsRestored;

  @override
  State<BackupSettings> createState() => _BackupSettingsState();
}

class _BackupSettingsState extends State<BackupSettings> {
  bool _busy = false;
  String? _result;
  String _stage = '';
  bool _failed = false;

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _result = null;
      _stage = '';
      _failed = false;
    });
    try {
      await work();
    } catch (error) {
      if (mounted) {
        setState(() {
          _result = '$error';
          _failed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() => _run(() async {
    setState(() => _stage = '백업 파일을 만드는 중…');
    final data = await widget.library.captureBackup();
    final bytes = await encryptBackup(data);
    if (!mounted) return;
    setState(() => _stage = '백업 파일 저장 위치를 선택해 주세요.');
    final saved = await widget.files.save(bytes);
    if (saved != null && mounted) {
      setState(() => _result = '백업 파일을 저장했습니다.');
    }
  });

  Future<void> _restore() => _run(() async {
    setState(() => _stage = '백업 파일을 선택해 주세요.');
    final bytes = await widget.files.open();
    if (bytes == null || !mounted) return;
    setState(() => _stage = '백업 파일을 확인하는 중…');
    final data = await decryptBackup(bytes);
    if (!mounted) return;
    final date = data.createdAt.toLocal();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('백업에서 복원'),
        content: Text(
          '${date.year}년 ${date.month}월 ${date.day}일 백업\n'
          '플레이리스트 ${data.playlistCount}개',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          TextButton(
            key: const Key('backup-confirm-restore'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('복원'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _stage = '플레이리스트와 설정을 복원하는 중…');
    final report = await widget.library.restoreBackup(data);
    String? settingsError = report.settingsError;
    if (settingsError == null) {
      try {
        await widget.onSettingsRestored?.call();
      } catch (error) {
        settingsError = '$error';
      }
    }
    if (!mounted) return;
    setState(() {
      _failed = settingsError != null;
      _result =
          '플레이리스트 ${report.playlistsAdded}개 추가'
          ' · ${report.playlistsMerged}개 병합\n'
          '${settingsError == null ? '백업 복원을 완료했습니다.' : '플레이리스트는 복원했지만 설정 적용을 완료하지 못했습니다.\n$settingsError'}';
    });
  });

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('백업/복원')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        children: [
          ListTile(
            key: const Key('backup-create'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.lock_outline),
            title: const Text('백업 만들기'),
            trailing: const Icon(Icons.chevron_right),
            enabled: !_busy,
            onTap: _create,
          ),
          const SizedBox(height: 16),
          ListTile(
            key: const Key('backup-restore'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.restore),
            title: const Text('복원'),
            trailing: const Icon(Icons.chevron_right),
            enabled: !_busy,
            onTap: _restore,
          ),
          if (_busy && _stage.isNotEmpty) ...[
            const SizedBox(height: 24),
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(_stage),
          ],
          if (_result != null) ...[
            const SizedBox(height: 24),
            Text(
              _result!,
              key: const Key('backup-result'),
              style: TextStyle(
                color: _failed ? Theme.of(context).colorScheme.error : null,
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
