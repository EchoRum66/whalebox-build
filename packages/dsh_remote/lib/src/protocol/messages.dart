// SPDX-FileCopyrightText: 2026 DSH Remote contributors
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Secure-channel plaintext: Remote messages and DSHF fragments.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../util/bytes.dart';
import 'control.dart';

/// Remote messages above this size are split into DSHF fragments before
/// Noise encryption.
const int secureFragmentChunkBytes = 48 * 1024;

/// Largest reassembled Remote message.
const int maxSecureMessageBytes = 4 * 1024 * 1024;

const int _fragmentHeaderBytes = 17;
const int _fragmentVersion = 1;
const int _maxInFlightMessages = 8;
const List<int> _fragmentMagic = [0x44, 0x53, 0x48, 0x46]; // DSHF

const List<String> remoteMessageTypes = ['rpc.request', 'rpc.response', 'rpc.error', 'event', 'hello'];

/// 本端实现的消息协议版本（与 control.dart 的 protocolVersion 同源）。
const int remoteProtocolVersion = protocolVersion;

/// 本端支持的能力（握手时交换；按能力决定行为，版本号只进日志与提示）。
const List<String> remoteCapabilities = <String>[
  'noise-ik',
  'compact-history',
  'pairing-v2',
  'update-api-v1',
];

/// 对端版本超出本端支持范围时抛这个（不冒到 UI，由上层转成提示）。
///
/// 0.1.9 起不再要求「v 完全相等」：电脑端先升级、手机端还是旧版时，严格相等会让
/// 整条通道直接失败，上层把它当成网络错误无限重连——那次电脑端崩溃就是这么来的。
/// 现在按区间判断（[minSupportedRemoteProtocol]..[remoteProtocolVersion]），
/// 超范围才报「不兼容」，并带上双方版本号，界面能说人话。
class UnsupportedVersionError extends ProtocolError {
  const UnsupportedVersionError(this.peerVersion, this.peerMin)
      : super('Unsupported Remote protocol version.', 'UNSUPPORTED_VERSION');

  /// 对端发来的 v。
  final int? peerVersion;

  /// 对端要求的最低版本（握手消息里带；可能没有）。
  final int? peerMin;

  bool get peerTooNew => peerVersion != null && peerVersion! > remoteProtocolVersion;
  bool get peerTooOld => peerVersion != null && peerVersion! < minSupportedRemoteProtocol;

  /// 给人看的一句话，界面直接显示。
  String get friendly {
    if (peerTooNew) {
      return '对方要求 ≥$peerVersion，本端 $remoteProtocolVersion，请更新鲸盒';
    }
    return '本端要求 ≥$minSupportedRemoteProtocol，对方 ${peerVersion ?? '未知'}，请更新电脑端 dsh';
  }
}

/// `{v: 1, id, type, timestamp, payload}`, only ever inside the Noise
/// channel.
class RemoteMessage {
  RemoteMessage(this.type, this.payload, {String? id, int? timestamp})
    : id = id ?? uuidV7(),
      timestamp = timestamp ?? DateTime.now().millisecondsSinceEpoch;

  factory RemoteMessage.rpcRequest(String method, Object? params, {String? id}) =>
      RemoteMessage('rpc.request', {'method': method, 'params': params}, id: id);

  /// 握手消息：交换版本与能力，不涉及任何业务数据。
  factory RemoteMessage.hello({
    int version = remoteProtocolVersion,
    int minPeer = minSupportedRemoteProtocol,
    List<String> capabilities = remoteCapabilities,
    String? id,
  }) =>
      RemoteMessage(
        'hello',
        <String, Object?>{
          'protocolVersion': version,
          'minPeerVersion': minPeer,
          'capabilities': capabilities,
        },
        id: id,
      );

  final String id;
  final String type;
  final int timestamp;
  final Object? payload;

  JsonMap toJson() => {'v': protocolVersion, 'id': id, 'type': type, 'timestamp': timestamp, 'payload': payload};

  Uint8List encode() => Uint8List.fromList(utf8.encode(jsonEncode(toJson())));

  /// Decode（0.1.9 起放宽）：
  ///  * UTF-8 / JSON 坏掉 → 抛 ProtocolError（上层断开重连）；
  ///  * `v` 缺失 → 当作本端版本；超出支持区间 → 抛 [UnsupportedVersionError]；
  ///  * 未知 type → **返回 null**，由调用方记日志丢弃（不再整条通道失败）；
  ///  * id / timestamp 缺失 → 用默认值补，不让一条消息搞死连接。
  static RemoteMessage? decode(List<int> bytes) {
    final Object? json;
    try {
      json = decodeWireJson(utf8.decode(bytes));
    } on FormatException {
      throw const ProtocolError('Remote message is not valid UTF-8 JSON.');
    }
    final map = asMap(json);
    if (map == null) throw const ProtocolError('Remote message is not a JSON object.');
    final rawVersion = asInt(map['v']);
    final version = rawVersion ?? remoteProtocolVersion;
    if (version > remoteProtocolVersion || version < minSupportedRemoteProtocol) {
      throw UnsupportedVersionError(version, null);
    }
    final type = map['type'];
    if (type is! String || !remoteMessageTypes.contains(type)) {
      return null;
    }
    final id = map['id'];
    final timestamp = asInt(map['timestamp']);
    return RemoteMessage(
      type,
      map['payload'],
      id: (id is String && id.isNotEmpty) ? id : null,
      timestamp: (timestamp != null && timestamp > 0 && timestamp <= maxSafeInteger) ? timestamp : null,
    );
  }
}

/// `rpc.error` payload.
class RpcErrorPayload {
  const RpcErrorPayload(this.requestId, this.code, this.message, {this.retryable, this.details});

  final String requestId;
  final String code;
  final String message;
  final bool? retryable;
  final Object? details;

  static RpcErrorPayload parse(Object? input) {
    final map = asMap(input);
    if (map == null) throw const ProtocolError('rpc.error payload must be an object.');
    final requestId = map['requestId'];
    final code = map['code'];
    final message = map['message'];
    if (requestId is! String || requestId.isEmpty) {
      throw const ProtocolError('rpc.error requestId is required.');
    }
    if (code is! String || code.isEmpty) throw const ProtocolError('rpc.error code is required.');
    if (message is! String || message.isEmpty) {
      throw const ProtocolError('rpc.error message is required.');
    }
    if (map.containsKey('retryable') && map['retryable'] is! bool) {
      throw const ProtocolError('rpc.error retryable must be a boolean.');
    }
    return RpcErrorPayload(requestId, code, message, retryable: map['retryable'] as bool?, details: map['details']);
  }
}

class _Assembly {
  _Assembly(this.total, this.totalBytes);
  final int total;
  final int totalBytes;
  final BytesBuilder bytes = BytesBuilder(copy: false);
  int received = 0;
}

/// Splits plaintext before Noise encryption and reassembles it after
/// decryption. Noise caps one transport message at 65535 bytes, so messages
/// above 48 KiB travel as DSHF fragments:
///
/// `DSHF` | version u8 (1) | messageId u32 | index u16 | total u16 |
/// totalBytes u32 | ≤ 48 KiB chunk, all big-endian. Fragments of one message
/// arrive contiguous and in order within one authenticated channel; any
/// duplicate, gap, length mismatch or over-limit size throws (close the
/// channel).
class SecureMessageCodec {
  int _nextMessageId = 1;
  final Map<int, _Assembly> _assemblies = {};

  List<Uint8List> encode(Uint8List message) {
    if (message.length > maxSecureMessageBytes) {
      throw const ProtocolError('Secure message exceeds the reassembly limit.', 'FRAME_TOO_LARGE');
    }
    if (message.length <= secureFragmentChunkBytes) return [message];
    final messageId = _nextMessageId;
    _nextMessageId = messageId == 0xffffffff ? 1 : messageId + 1;
    final total = (message.length + secureFragmentChunkBytes - 1) ~/ secureFragmentChunkBytes;
    final frames = <Uint8List>[];
    for (var index = 0; index < total; index++) {
      final start = index * secureFragmentChunkBytes;
      final end = start + secureFragmentChunkBytes < message.length ? start + secureFragmentChunkBytes : message.length;
      final frame = Uint8List(_fragmentHeaderBytes + end - start);
      frame.setRange(0, 4, _fragmentMagic);
      final view = ByteData.sublistView(frame);
      view.setUint8(4, _fragmentVersion);
      view.setUint32(5, messageId);
      view.setUint16(9, index);
      view.setUint16(11, total);
      view.setUint32(13, message.length);
      frame.setRange(_fragmentHeaderBytes, frame.length, message, start);
      frames.add(frame);
    }
    return frames;
  }

  /// Returns the complete message, or `null` while a fragmented message is
  /// still incomplete.
  Uint8List? decode(Uint8List frame) {
    if (!_isFragment(frame)) return frame;
    if (frame.length < _fragmentHeaderBytes || frame[4] != _fragmentVersion) {
      throw const ProtocolError('Secure fragment header is invalid.');
    }
    final view = ByteData.sublistView(frame);
    final messageId = view.getUint32(5);
    final index = view.getUint16(9);
    final total = view.getUint16(11);
    final totalBytes = view.getUint32(13);
    if (messageId == 0 ||
        total < 2 ||
        index >= total ||
        totalBytes <= secureFragmentChunkBytes ||
        totalBytes > maxSecureMessageBytes ||
        total != (totalBytes + secureFragmentChunkBytes - 1) ~/ secureFragmentChunkBytes) {
      throw const ProtocolError('Secure fragment metadata is invalid.');
    }
    final remaining = totalBytes - index * secureFragmentChunkBytes;
    final expected = remaining < secureFragmentChunkBytes ? remaining : secureFragmentChunkBytes;
    final chunkLength = frame.length - _fragmentHeaderBytes;
    if (chunkLength != expected) throw const ProtocolError('Secure fragment length is invalid.');

    var assembly = _assemblies[messageId];
    if (assembly == null) {
      if (index != 0 || _assemblies.length >= _maxInFlightMessages) {
        throw const ProtocolError('Secure fragment sequence is invalid.');
      }
      assembly = _assemblies[messageId] = _Assembly(total, totalBytes);
    }
    final chunksSoFar = assembly.received == 0
        ? 0
        : (assembly.received + secureFragmentChunkBytes - 1) ~/ secureFragmentChunkBytes;
    if (assembly.total != total || assembly.totalBytes != totalBytes || index != chunksSoFar) {
      _assemblies.remove(messageId);
      throw const ProtocolError('Secure fragment sequence is invalid.');
    }
    assembly.bytes.add(Uint8List.sublistView(frame, _fragmentHeaderBytes));
    assembly.received += chunkLength;
    if (index + 1 < total) return null;
    _assemblies.remove(messageId);
    if (assembly.received != totalBytes) {
      throw const ProtocolError('Secure message length is invalid.');
    }
    return assembly.bytes.takeBytes();
  }

  void reset() {
    _nextMessageId = 1;
    _assemblies.clear();
  }

  static bool _isFragment(Uint8List frame) {
    if (frame.length < _fragmentMagic.length) return false;
    for (var i = 0; i < _fragmentMagic.length; i++) {
      if (frame[i] != _fragmentMagic[i]) return false;
    }
    return true;
  }
}
