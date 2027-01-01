/// Using the page like a person: find by label and role, mouse, keyboard.
library;

import 'dart:convert';
import 'dart:math';

import 'tab.dart';

/// A control as the semantics tree shows it.
typedef Node = ({
  String name,
  String role,
  String? value,
  String id,
  double x,
  double y,
  double w,
  double h,
  bool disabled,
  bool checked,
});

/// The bits of CDP's `modifiers`.
const alt = 1;

/// Control.
const ctrl = 2;

/// Shift.
const shift = 8;

const _keys = <String, (String, int)>{
  'Enter': ('Enter', 13),
  'Tab': ('Tab', 9),
  'Escape': ('Escape', 27),
  'Backspace': ('Backspace', 8),
  'Delete': ('Delete', 46),
  'Home': ('Home', 36),
  'End': ('End', 35),
  'ArrowLeft': ('ArrowLeft', 37),
  'ArrowUp': ('ArrowUp', 38),
  'ArrowRight': ('ArrowRight', 39),
  'ArrowDown': ('ArrowDown', 40),
};

String _query(String? label, String? role, {required bool contains}) =>
    'window.__e2e.find(${jsonEncode(label)}, ${jsonEncode(role)}, $contains)';

/// Finding and using controls. A label starting with `#` is a semantics
/// identifier (`#newMail`, `#status-saved`); with `contains` it is its start.
extension Controls on Tab {
  /// Every visible control that matches.
  Future<List<Node>> all({
    String? label,
    String? role,
    bool contains = false,
  }) async {
    final found = await js(
      '${_query(label, role, contains: contains)}'
      '.map(e => window.__e2e.info(e))',
    ) as List<Object?>?;
    return [
      for (final raw in found ?? const [])
        if (raw case final Map<String, Object?> n)
          (
            name: n['name']! as String,
            role: n['role']! as String,
            value: n['value'] as String?,
            id: n['id']! as String,
            x: (n['x']! as num).toDouble(),
            y: (n['y']! as num).toDouble(),
            w: (n['w']! as num).toDouble(),
            h: (n['h']! as num).toDouble(),
            disabled: n['disabled']! as bool,
            checked: n['checked']! as bool,
          ),
    ];
  }

  /// The [nth] match, once it is there and held still for two looks.
  Future<Node> find(
    String? label, {
    String? role,
    int nth = 0,
    bool contains = false,
    double timeout = 10,
  }) async {
    final what = 'control "$label"${role == null ? '' : ' ($role)'}';
    Node? before;
    for (var i = 0; i < timeout * 20; i++) {
      final found = await all(label: label, role: role, contains: contains);
      final here = found.length > nth ? found[nth] : null;
      if (here != null && here == before) return here;
      before = here;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await screenshot('missing');
    final seen = [
      for (final n in await all())
        '${n.role}:${n.name}${n.id.isEmpty ? '' : '#${n.id}'}',
    ];
    throw StateError('no $what; the page has $seen');
  }

  /// Waits until no control matches.
  Future<void> gone(String label, {String? role, double timeout = 10}) => wait(
    '${_query(label, role, contains: false)}.length === 0',
    timeout: timeout,
    what: 'no control "$label"',
  );

  /// The mouse to a point.
  Future<void> mouse(
    String type,
    double x,
    double y, {
    int clicks = 0,
    int modifiers = 0,
  }) => call('Input.dispatchMouseEvent', {
    'type': type,
    'x': x,
    'y': y,
    'button': clicks == 0 ? 'none' : 'left',
    'clickCount': clicks,
    'modifiers': modifiers,
  });

  /// A real press and release at a point.
  Future<void> clickAt(double x, double y, {int modifiers = 0}) async {
    await mouse('mouseMoved', x, y);
    await mouse('mousePressed', x, y, clicks: 1, modifiers: modifiers);
    await mouse('mouseReleased', x, y, clicks: 1, modifiers: modifiers);
  }

  /// Clicks the middle of a control.
  Future<Node> click(
    String label, {
    String? role,
    int nth = 0,
    bool contains = false,
    double timeout = 10,
  }) async {
    final node = await find(
      label,
      role: role,
      nth: nth,
      contains: contains,
      timeout: timeout,
    );
    await clickAt(node.x + node.w / 2, node.y + node.h / 2);
    return node;
  }

  /// Moves the mouse onto a control.
  Future<void> hover(String label, {String? role}) async {
    final node = await find(label, role: role);
    await mouse('mouseMoved', node.x + node.w / 2, node.y + node.h / 2);
  }

  /// A finger on a control for [hold]; [during] runs before the lift.
  Future<void> touch(
    String label, {
    Duration hold = const Duration(milliseconds: 50),
    Future<void> Function()? during,
  }) async {
    final node = await find(label);
    await call('Input.dispatchTouchEvent', {
      'type': 'touchStart',
      'touchPoints': [
        {'x': node.x + node.w / 2, 'y': node.y + node.h / 2},
      ],
    });
    await Future<void>.delayed(hold);
    await during?.call();
    await call('Input.dispatchTouchEvent', {
      'type': 'touchEnd',
      'touchPoints': <Object?>[],
    });
  }

  /// The painted pixels of a control, as base64 PNG, the mouse kept away: an
  /// icon is only paint, so this is how one is told from another.
  Future<String> pixels(Node node) => pixelsIn(node.x, node.y, node.w, node.h);

  /// The painted pixels of a part of the page, as [pixels].
  Future<String> pixelsIn(double x, double y, double w, double h) async {
    await mouse('mouseMoved', 0, 0);
    final shot = await call('Page.captureScreenshot', {
      'clip': {'x': x, 'y': y, 'width': w, 'height': h, 'scale': 1},
    });
    return '${shot['data']}';
  }

  /// Types into whatever has the focus, once the page has drawn it: nobody
  /// types in the same frame as his click, and the web engine drops that.
  Future<void> type(String text) async {
    await js(
      'new Promise(r => requestAnimationFrame(() => requestAnimationFrame('
      '() => setTimeout(r, 0))))',
    );
    await call('Input.insertText', {'text': text});
  }

  /// Presses a named key or one letter.
  Future<void> key(String key, {int modifiers = 0}) async {
    final (code, vk) =
        _keys[key] ??
        ('Key${key.toUpperCase()}', key.toUpperCase().codeUnitAt(0));
    final printed = key == 'Enter' && modifiers == 0;
    for (final kind in [if (printed) 'keyDown' else 'rawKeyDown', 'keyUp']) {
      await call('Input.dispatchKeyEvent', {
        'type': kind,
        'key': key,
        'code': code,
        'windowsVirtualKeyCode': vk,
        'modifiers': modifiers,
        if (printed && kind == 'keyDown') 'text': '\r',
      });
    }
  }

  /// Gives a field the focus, unless it has it. The press lands in its far
  /// corner, so in a long text the cursor goes to the end.
  Future<void> focus(String label, {int nth = 0}) async {
    final node = await find(label, role: 'textbox', nth: nth);
    final field = '${_query(label, 'textbox', contains: false)}[$nth]';
    if (await js('window.__e2e.focused() !== $field') == true) {
      // A field that reaches under the tools at the bottom is pressed in its top
      // corner instead.
      final low = node.y + node.h - 4;
      final shown = (await js('innerHeight - 90'))! as num;
      await clickAt(node.x + node.w - 4, low < shown ? low : node.y + 4);
      await wait('window.__e2e.focused() === $field', what: 'focus on $label');
    }
    // The page writes the value into the field a frame later.
    await js('new Promise(r => setTimeout(r, 150))');
  }

  /// The text of a field, which the page fills only while it has the focus.
  Future<String> fieldText(String label, {int nth = 0}) async {
    await focus(label, nth: nth);
    return await focusedText();
  }

  /// What the focused field holds.
  Future<String> focusedText() async =>
      await js('window.__e2e.focused()?.value ?? ""') as String? ?? '';

  /// Focuses a field and replaces what it holds.
  Future<void> fill(String label, String text, {int nth = 0}) async {
    await click(label, role: 'textbox', nth: nth);
    await wait('window.__e2e.focused()?.value !== undefined', what: 'focus');
    // The page writes the value into the field a frame later.
    await js('new Promise(r => setTimeout(r, 150))');
    if ((await focusedText()).isNotEmpty) {
      await selectAll();
      await key('Backspace');
    }
    await type(text);
  }

  /// Ctrl+A in the focused field.
  Future<void> selectAll() async {
    await call('Input.dispatchKeyEvent', {
      'type': 'rawKeyDown',
      'key': 'a',
      'code': 'KeyA',
      'windowsVirtualKeyCode': 65,
      'modifiers': ctrl,
      'commands': ['selectAll'],
    });
    await call('Input.dispatchKeyEvent', {'type': 'keyUp', 'key': 'a'});
  }

  /// Selects UTF-16 units [start] to [end] of the focused field by keyboard.
  Future<void> select(int start, int end) async {
    final text = await focusedText();
    int steps(int from, int to) => text.substring(from, to).runes.length;
    // Ctrl+Home only goes to the start of the line here; this goes to the top.
    await selectAll();
    await key('ArrowLeft');
    for (var i = 0; i < steps(0, start); i++) {
      await key('ArrowRight');
    }
    for (var i = 0; i < steps(start, max(start, end)); i++) {
      await key('ArrowRight', modifiers: shift);
    }
  }

  /// Selects the first [needle] of the focused field.
  Future<(int, int)> selectText(String needle) async {
    final at = (await focusedText()).indexOf(needle);
    if (at < 0) throw StateError('"$needle" is not in the field');
    await select(at, at + needle.length);
    return (at, at + needle.length);
  }
}
