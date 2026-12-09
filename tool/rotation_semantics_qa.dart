// QA-only trace of the exact semantics updates sent to the native engine.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'rotation_mockup.dart' as demo;

late File _trace;
int _sequence = 0;

void _record(Map<String, Object?> value) {
  _trace.writeAsStringSync(
    '${jsonEncode({'time': DateTime.now().toIso8601String(), ...value})}\n',
    mode: FileMode.append,
    flush: true,
  );
}

Future<void> main() async {
  final app = File(Platform.resolvedExecutable).parent.parent.parent;
  final folder = Directory('${app.parent.path}/rotation-semantics-diagnostics')
    ..createSync(recursive: true);
  final name = app.uri.pathSegments.where((part) => part.isNotEmpty).last;
  _trace = File('${folder.path}/$name.jsonl');
  _record({'event': 'start', 'app': app.path});
  final libc = DynamicLibrary.process();
  final allocate = libc
      .lookupFunction<
        Pointer<Uint8> Function(IntPtr),
        Pointer<Uint8> Function(int)
      >('malloc');
  final release = libc
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');
  final logFile = File('${folder.path}/$name.stderr.log');
  logFile.writeAsStringSync('', mode: FileMode.append);
  final logPath = [...utf8.encode(logFile.path), 0];
  final nativeLog = allocate(logPath.length);
  if (nativeLog == nullptr) throw StateError('Cannot allocate QA log path');
  nativeLog.asTypedList(logPath.length).setAll(0, logPath);
  final open = libc
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Int32),
        int Function(Pointer<Uint8>, int)
      >('open');
  final dup2 = libc
      .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
        'dup2',
      );
  final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'close',
  );
  // macOS O_WRONLY | O_APPEND; only this QA process is redirected.
  final fd = open(nativeLog, 0x0001 | 0x0008);
  release(nativeLog);
  if (fd < 0) throw StateError('Cannot open QA native log');
  final redirected = dup2(fd, 2);
  close(fd);
  if (redirected < 0) throw StateError('Cannot redirect QA native log');
  final binding = _TraceBinding();
  binding.addSemanticsEnabledListener(() {
    _record({
      'event': 'semantics-enabled',
      'framework': binding.semanticsEnabled,
      'native': ui.PlatformDispatcher.instance.semanticsEnabled,
    });
  });
  await demo.main();
}

class _TraceBinding extends WidgetsFlutterBinding {
  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() => _TraceBuilder();
}

class _TraceBuilder implements ui.SemanticsUpdateBuilder {
  final _delegate = ui.SemanticsUpdateBuilder();
  final List<Map<String, Object?>> _nodes = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #updateNode) {
      final args = invocation.namedArguments;
      _nodes.add({
        'id': args[#id],
        'label': args[#label],
        'value': args[#value],
        'tooltip': args[#tooltip],
        'children': (args[#childrenInTraversalOrder] as Iterable<int>).toList(),
        'hitChildren': (args[#childrenInHitTestOrder] as Iterable<int>)
            .toList(),
      });
      return Function.apply(
        _delegate.updateNode,
        invocation.positionalArguments,
        invocation.namedArguments,
      );
    }
    if (invocation.memberName == #updateCustomAction) {
      return Function.apply(
        _delegate.updateCustomAction,
        invocation.positionalArguments,
        invocation.namedArguments,
      );
    }
    return super.noSuchMethod(invocation);
  }

  @override
  ui.SemanticsUpdate build() {
    _record({
      'event': 'semantics',
      'sequence': ++_sequence,
      'nativeEnabled': ui.PlatformDispatcher.instance.semanticsEnabled,
      'nodes': _nodes,
    });
    return _delegate.build();
  }
}
