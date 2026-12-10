import { z } from "zod";

/**
 * Wire contract shared by the API and the mobile client.
 * Everything that crosses the network is validated with these schemas.
 */

export const USERNAME_RE = /^[a-z0-9_]{3,24}$/;

export const Platform = z.enum(["ios", "android", "macos", "windows", "web", "unknown"]);
export type Platform = z.infer<typeof Platform>;

export const UserDto = z.object({
  id: z.string(),
  username: z.string(),
  displayName: z.string(),
  avatarUrl: z.string().nullable(),
  lastSeenAt: z.string().nullable(),
});
export type UserDto = z.infer<typeof UserDto>;

export const ConversationKind = z.enum(["direct", "group"]);
export type ConversationKind = z.infer<typeof ConversationKind>;

export const MessageType = z.enum(["text", "image", "video", "audio", "file", "system", "call"]);
export type MessageType = z.infer<typeof MessageType>;

export const AttachmentDto = z.object({
  id: z.string(),
  kind: z.enum(["image", "video", "audio", "file"]),
  filename: z.string(),
  mime: z.string(),
  bytes: z.number().int().nonnegative(),
  width: z.number().int().nullable().optional(),
  height: z.number().int().nullable().optional(),
  durationMs: z.number().int().nullable().optional(),
  url: z.string(),
  sha256: z.string().nullable().optional(),
});
export type AttachmentDto = z.infer<typeof AttachmentDto>;

export const MessageBody = z.object({
  text: z.string().max(8000).optional(),
  caption: z.string().max(2000).optional(),
  attachmentIds: z.array(z.string()).max(10).optional(),
  callId: z.string().optional(),
  replyAttachmentId: z.string().optional(),
});
export type MessageBody = z.infer<typeof MessageBody>;

export const MessageDto = z.object({
  id: z.string(),
  seq: z.string(),
  conversationId: z.string(),
  senderId: z.string().nullable(),
  clientId: z.string().nullable(),
  type: MessageType,
  body: MessageBody,
  attachments: z.array(AttachmentDto),
  replyTo: z.string().nullable(),
  createdAt: z.string(),
  editedAt: z.string().nullable(),
  deletedAt: z.string().nullable(),
  archived: z.boolean().optional(),
});
export type MessageDto = z.infer<typeof MessageDto>;

export const ConversationDto = z.object({
  id: z.string(),
  kind: ConversationKind,
  title: z.string().nullable(),
  avatarUrl: z.string().nullable(),
  members: z.array(UserDto),
  lastMessage: MessageDto.nullable(),
  unreadCount: z.number().int().nonnegative(),
  lastReadSeq: z.string(),
  peerLastReadSeq: z.string().default("0"),
  peerLastDeliveredSeq: z.string().default("0"),
  latestSeq: z.string(),
  mutedUntil: z.string().nullable(),
  retentionDays: z.number().int().nullable(),
  createdAt: z.string(),
});
export type ConversationDto = z.infer<typeof ConversationDto>;

export const CallMode = z.enum(["audio", "video"]);
export type CallMode = z.infer<typeof CallMode>;

export const CallDto = z.object({
  id: z.string(),
  conversationId: z.string(),
  initiatorId: z.string(),
  mode: CallMode,
  provider: z.enum(["sfu", "mesh"]),
  status: z.enum(["ringing", "active", "ended", "missed", "declined"]),
  version: z.number().int().nonnegative().default(0),
  participants: z.array(z.object({
    userId: z.string(),
    state: z.enum(["invited", "joined", "left", "declined", "missed"]),
  })),
  roomName: z.string().nullable(),
  startedAt: z.string().nullable(),
  endedAt: z.string().nullable(),
  createdAt: z.string(),
});
export type CallDto = z.infer<typeof CallDto>;

/**
 * A participant's call state is global, not scoped to the DM currently on
 * screen. `call.presence` tells a user's conversation peers that they are in a
 * live call even when that call belongs to a different conversation.
 */
export const CallPresenceDto = z.object({
  userId: z.string(),
  inCall: z.boolean(),
  callId: z.string().nullable(),
  conversationId: z.string().nullable(),
  mode: CallMode.nullable(),
  status: z.enum(["ringing", "active"]).nullable(),
  version: z.number().int().nonnegative().default(0),
  updatedAt: z.string(),
});
export type CallPresenceDto = z.infer<typeof CallPresenceDto>;

/* -------------------------------------------------------------------------- */
/* REST payloads                                                              */
/* -------------------------------------------------------------------------- */

export const RegisterInput = z.object({
  username: z.string().regex(USERNAME_RE, "3-24 chars: a-z, 0-9, underscore"),
  password: z.string().min(8).max(200),
  displayName: z.string().min(1).max(60),
  device: z.object({
    id: z.string().min(8).max(64),
    name: z.string().min(1).max(80).default("Mobile"),
    platform: Platform.default("unknown"),
  }),
});

export type RegisterInput = z.infer<typeof RegisterInput>;

export const LoginInput = z.object({
  username: z.string().min(1).max(64),
  password: z.string().min(1).max(200),
  device: z.object({
    id: z.string().min(8).max(64),
    name: z.string().min(1).max(80).default("Mobile"),
    platform: Platform.default("unknown"),
  }),
});

export type LoginInput = z.infer<typeof LoginInput>;

export const RefreshInput = z.object({
  refreshToken: z.string().min(20),
  deviceId: z.string().min(8).max(64),
});

export const AuthTokens = z.object({
  accessToken: z.string(),
  refreshToken: z.string(),
  accessExpiresIn: z.number().int(),
  user: UserDto,
  deviceId: z.string(),
});

export type AuthTokens = z.infer<typeof AuthTokens>;

export const CreateConversationInput = z.object({
  kind: ConversationKind.default("direct"),
  title: z.string().min(1).max(80).optional(),
  memberIds: z.array(z.string()).min(1).max(200),
  retentionDays: z.number().int().min(1).max(3650).nullable().optional(),
});

export type CreateConversationInput = z.infer<typeof CreateConversationInput>;

export const SendMessageInput = z.object({
  clientId: z.string().min(1).max(64),
  conversationId: z.string(),
  type: MessageType.default("text"),
  body: MessageBody.default({}),
  replyTo: z.string().nullable().optional(),
});

export const ListMessagesQuery = z.object({
  before: z.string().regex(/^\d+$/).optional(),
  after: z.string().regex(/^\d+$/).optional(),
  limit: z.coerce.number().int().min(1).max(500).default(40),
});

export const CallStartInput = z.object({
  conversationId: z.string(),
  mode: CallMode.default("audio"),
});

export const CallTokenInput = z.object({
  callId: z.string(),
  screenShare: z.boolean().default(false),
});

export const PushTokenInput = z.object({
  deviceId: z.string().min(8).max(64),
  token: z.string().min(8).max(256),
  platform: Platform,
});

/* -------------------------------------------------------------------------- */
/* WebSocket frames                                                           */
/* -------------------------------------------------------------------------- */

export const WsClientFrame = z.discriminatedUnion("t", [
  z.object({ t: z.literal("ping") }),
  z.object({
    t: z.literal("message.send"),
    clientId: z.string().min(1).max(64),
    conversationId: z.string(),
    type: MessageType.default("text"),
    body: MessageBody.default({}),
    replyTo: z.string().nullable().optional(),
  }),
  z.object({ t: z.literal("typing"), conversationId: z.string(), state: z.enum(["start", "stop"]) }),
  z.object({ t: z.literal("read"), conversationId: z.string(), upToSeq: z.string() }),
  z.object({ t: z.literal("delivered"), conversationId: z.string(), upToSeq: z.string() }),
  z.object({ t: z.literal("presence"), state: z.enum(["active", "background"]) }),
  z.object({ t: z.literal("call.invite"), conversationId: z.string(), mode: CallMode }),
  z.object({ t: z.literal("call.accept"), callId: z.string() }),
  z.object({ t: z.literal("call.reject"), callId: z.string(), reason: z.string().max(200).optional() }),
  z.object({ t: z.literal("call.end"), callId: z.string() }),
  z.object({
    t: z.literal("call.signal"),
    callId: z.string(),
    to: z.string(),
    data: z.record(z.string(), z.unknown()),
  }),
]);
export type WsClientFrame = z.infer<typeof WsClientFrame>;

export const WsServerFrame = z.discriminatedUnion("t", [
  z.object({ t: z.literal("ready"), userId: z.string(), serverTime: z.string(), sessionId: z.string() }),
  z.object({ t: z.literal("pong") }),
  z.object({ t: z.literal("error"), code: z.string(), message: z.string() }),
  z.object({ t: z.literal("message.new"), message: MessageDto }),
  z.object({ t: z.literal("message.ack"), clientId: z.string(), message: MessageDto }),
  z.object({ t: z.literal("message.updated"), message: MessageDto }),
  z.object({ t: z.literal("typing"), conversationId: z.string(), userId: z.string(), state: z.enum(["start", "stop"]) }),
  z.object({ t: z.literal("read"), conversationId: z.string(), userId: z.string(), upToSeq: z.string() }),
  z.object({ t: z.literal("delivered"), conversationId: z.string(), userId: z.string(), upToSeq: z.string() }),
  z.object({ t: z.literal("presence"), userId: z.string(), online: z.boolean(), lastSeenAt: z.string().nullable() }),
  z.object({ t: z.literal("profile.updated"), user: UserDto }),
  z.object({ t: z.literal("call.ring"), call: CallDto }),
  z.object({ t: z.literal("call.state"), call: CallDto }),
  z.object({
    t: z.literal("call.presence"),
    userId: z.string(),
    inCall: z.boolean(),
    callId: z.string().nullable(),
    conversationId: z.string().nullable(),
    mode: CallMode.nullable(),
    status: z.enum(["ringing", "active"]).nullable(),
    version: z.number().int().nonnegative().default(0),
    updatedAt: z.string(),
  }),
  z.object({ t: z.literal("call.signal"), callId: z.string(), from: z.string(), data: z.record(z.string(), z.unknown()) }),
]);
export type WsServerFrame = z.infer<typeof WsServerFrame>;

export function encodeFrame(frame: WsServerFrame): string {
  return JSON.stringify(frame);
}

export function decodeServerFrame(raw: string): WsServerFrame | null {
  try {
    const parsed = WsServerFrame.safeParse(JSON.parse(raw));
    return parsed.success ? parsed.data : null;
  } catch {
    return null;
  }
}

/* -------------------------------------------------------------------------- */
/* Errors                                                                     */
/* -------------------------------------------------------------------------- */

export const ApiErrorBody = z.object({
  error: z.object({
    code: z.string(),
    message: z.string(),
    details: z.unknown().optional(),
  }),
});
export type ApiErrorBody = z.infer<typeof ApiErrorBody>;

export const MAX_TEXT_LENGTH = 8000;
