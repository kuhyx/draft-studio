/// The line drawings of every icon, in a 24 by 24 box.
///
/// SVG path data, one path after another with `;` between them. `O x y r` is
/// a circle, which path data has no short form for. No comment names an icon:
/// the keys do.
const iconPaths = <String, String>{
  'mailPlus': 'M3 6h13v12H3z;m3 6 6.5 6L16 6;M19 8v6M16 11h6',
  'textPlus': 'M5 3h9l4 4v6;M5 3v18h9;M8 9h6M8 13h5;M19 15v6M16 18h6',
  'mail': 'M3 6h18v12H3z;m3 6 9 7 9-7',
  'text': 'M6 3h9l4 4v14H6z;M9 10h7M9 14h7M9 18h4',
  'trash': 'M4 7h16M10 11v6M14 11v6;M6 7l1 13h10l1-13M9 7V4h6v3',
  'back': 'M15 5 8 12l7 7',
  'globe': 'O12 12 9;M3 12h18M12 3c3 3.5 3 14 0 18M12 3c-3 3.5-3 14 0 18',
  'undo': 'M9 14 4 9l5-5;M4 9h11a5 5 0 0 1 0 10h-3',
  'redo': 'm15 14 5-5-5-5;M20 9H9a5 5 0 0 0 0 10h3',
  'history': 'O12 12 9;M12 7v5l3 3',
  'send': 'M4 12 20 4l-6 16-3-7z;m11 13 9-9',
  'ask':
      'O12 12 9;M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.3-1 1-1 1.7v.5;'
      ' M12 17.5v.01',
  'rewrite':
      'M20 11a8 8 0 0 0-14.6-4.5L4 8;M4 4v4h4;M4 13a8 8 0 0 0 14.6 4.5L20 16;'
      ' M20 20v-4h-4',
  'change': 'M4 20h4L19 9l-4-4L4 16z;m13 7 4 4',
  'check': 'm5 12 5 5 9-10',
  'x': 'M6 6l12 12M18 6 6 18',
  'preflight': 'M3 12h3M9 12h3M15 12h5;m17 8 4 4-4 4',
  'checkAll': 'm2 12 5 5 9-10;m11 16 1 1 9-10',
  'xAll': 'M4 6l10 12M14 6 4 18;M14 9l6 6M20 9l-6 6',
  'gmail': 'M3 6h14v12H3z;m3 6 7 6 7-6;M17 15h5M19.5 12.5 22 15l-2.5 2.5',
  'alert': 'O12 12 9;M12 7v6M12 16.5v.01',
  'spinner': 'M12 3a9 9 0 1 0 9 9',
  'to': 'O12 8 4;M4 21a8 8 0 0 1 16 0',
  'subject': 'M5 5h14M12 5v14',
  'lang':
      'M4 5h9M8.5 3v2M6 5c1 4 4 7 7 8M11 5c-1 4-4 7-7 8;m13 21 4-9 4 9M14.5 '
      '18h5',
  'quote': 'M7 7h4v4c0 3-2 5-4 6M15 7h4v4c0 3-2 5-4 6',
  'approve': 'M12 3 5 6v5c0 4.5 3 8 7 10 4-2 7-5.5 7-10V6z',
  'approved':
      'M12 3 5 6v5c0 4.5 3 8 7 10 4-2 7-5.5 7-10V6z;m8.5 12 2.5 2.5 4.5-5',
  'pdf': 'M6 3h9l4 4v14H6z;M12 9v7M9 13l3 3 3-3',
  'whatsapp':
      'M4 20l1.4-4.2A8.5 8.5 0 1 1 8.4 18.7z;M9 8.5c0 3.6 2.9 6.5 6.5 '
      '6.5l.9-1.6-2-1.1-1 .9a4.5 4.5 0 0 1-2.2-2.2l.9-1-1.1-2z',
  'imageOff': 'M4 5h16v14H4z;m4 16 5-5 4 4 2-2 5 5;O15.5 9 1.5;M3 3l18 18',
  'login': 'O8 15 4;M11 12l9-9M16 7l3 3M14 9l2 2',
  'retry': 'M20 12a8 8 0 1 1-2.4-5.7;M20 4v5h-5',
  'expand': 'M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5',
  'hourglass':
      'M7 3h10M7 21h10;M8 3c0 6 8 6 8 9c0 3-8 3-8 9M16 3c0 6-8 6-8 9c0 3 '
      '8 3 8 9',
  'ban': 'O12 12 9;M5.6 5.6l12.8 12.8',
  'post': 'M12 16V4M7 9l5-5 5 5;M4 20h16',
  'keys': 'M3 7h18v10H3z;M7 11h.01M11 11h.01M15 11h.01M8 14h8',
  'swap': 'M7 4v14M4 15l3 3 3-3;M17 20V6M14 9l3-3 3 3',
  'form': 'M4 4h16v16H4z;M8 9h8M8 13h4;M13 17h5M16 15l2 2-2 2',
};
