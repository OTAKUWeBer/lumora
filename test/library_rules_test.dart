import 'package:flutter_test/flutter_test.dart';
import 'package:lumora/data/scanner.dart';

void main() {
  const rules = LibraryRules();
  const off = LibraryRules(chatAudio: false, recordings: false);

  test('WhatsApp audio and voice notes are left out by default', () {
    expect(rules.leavesOut('/storage/emulated/0/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Audio/AUD-1.mp3'), isTrue);
    expect(rules.leavesOut('/storage/emulated/0/WhatsApp/Media/WhatsApp Voice Notes/202601/PTT-1.opus'), isTrue);
    expect(rules.leavesOut('/storage/emulated/0/Android/media/com.whatsapp.w4b/WhatsApp Business/Media/x.mp3'), isTrue);
  });

  test('recordings are left out by default', () {
    expect(rules.leavesOut('/storage/emulated/0/Recordings/Call/call-1.m4a'), isTrue);
    expect(rules.leavesOut('/storage/emulated/0/MIUI/sound_recorder/rec.mp3'), isTrue);
    expect(rules.leavesOut(r'C:\Users\me\Documents\Call recordings\a.mp3'.replaceAll(r'\', '/')), isTrue);
  });

  test('music is kept, and nothing is left out once switched off', () {
    expect(rules.leavesOut('/storage/emulated/0/Music/Queen - Bohemian Rhapsody.mp3'), isFalse);
    expect(rules.leavesOut('/storage/emulated/0/Telegram/Telegram Audio/song.mp3'), isFalse);
    expect(rules.leavesOut('/storage/emulated/0/Music/Recorder Band - Live.mp3'), isFalse); // only folder names count
    expect(off.leavesOut('/storage/emulated/0/WhatsApp/Media/WhatsApp Audio/a.mp3'), isFalse);
    expect(off.leavesOut('/storage/emulated/0/Recordings/a.mp3'), isFalse);
  });
}
