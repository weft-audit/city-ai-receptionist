import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import {
  AUDIT_EVENT_SCHEMA,
  ActionPermissionRecord,
  AuditEvent,
  AuditEventInput,
  AuditHead,
  AuditHealth,
  PermissionStatus
} from './AuditContracts';
import { AuditHash, CanonicalJson } from './CanonicalJson';

const AUDIT_SCOPE: string = 'device';
const AUDIT_DB_NAME: string = 'saig_audit_v1.db';
const MAX_EVENT_BYTES: number = 16 * 1024;

interface EventHashMaterial {
  schema_version: string;
  event_seq: number;
  run_id: string;
  task_id: string;
  event_type: string;
  payload: Record<string, Object>;
  prev_event_hash: string;
  recorded_at: string;
}

interface PermissionTransitionInput {
  request_id: string;
  from_statuses: string[];
  to_status: string;
  event_type: string;
  payload: Record<string, Object>;
  receipt_sha256: string;
}

export class AuditChain {
  static async computeEventHash(event: AuditEvent): Promise<string> {
    const material: EventHashMaterial = {
      schema_version: event.schema_version,
      event_seq: event.event_seq,
      run_id: event.run_id,
      task_id: event.task_id,
      event_type: event.event_type,
      payload: event.payload,
      prev_event_hash: event.prev_event_hash,
      recorded_at: event.recorded_at
    };
    return AuditHash.sha256Object(material);
  }

  static async verify(events: AuditEvent[]): Promise<boolean> {
    if (events.length === 0) {
      return true;
    }
    let expectedSequence = events[0].event_seq;
    let previousHash = events[0].prev_event_hash;
    for (const event of events) {
      if (event.event_seq !== expectedSequence ||
        event.prev_event_hash !== previousHash ||
        event.schema_version !== AUDIT_EVENT_SCHEMA) {
        return false;
      }
      const expectedHash = await AuditChain.computeEventHash(event);
      if (event.event_hash !== expectedHash) {
        return false;
      }
      previousHash = event.event_hash;
      expectedSequence += 1;
    }
    return true;
  }
}

export class LocalAuditLedger {
  private static instance: LocalAuditLedger | null = null;
  private static opening: Promise<LocalAuditLedger> | null = null;

  private store: relationalStore.RdbStore | null = null;
  private ready = false;
  private blocked = false;
  private reasonCode = 'AUDIT_NOT_INITIALIZED';
  private writeTail: Promise<void> = Promise.resolve();
  private eventCount = 0;
  private readonly encoder: util.TextEncoder = new util.TextEncoder();

  private constructor() {
  }

  static async open(context: common.UIAbilityContext): Promise<LocalAuditLedger> {
    if (LocalAuditLedger.instance !== null) {
      return LocalAuditLedger.instance;
    }
    if (LocalAuditLedger.opening !== null) {
      return LocalAuditLedger.opening;
    }
    const opening = LocalAuditLedger.openNew(context);
    LocalAuditLedger.opening = opening;
    try {
      const ledger = await opening;
      LocalAuditLedger.instance = ledger;
      return ledger;
    } finally {
      LocalAuditLedger.opening = null;
    }
  }

  private static async openNew(
    context: common.UIAbilityContext
  ): Promise<LocalAuditLedger> {
    const ledger = new LocalAuditLedger();
    try {
      const config: relationalStore.StoreConfig = {
        name: AUDIT_DB_NAME,
        securityLevel: relationalStore.SecurityLevel.S3,
        encrypt: true
      };
      ledger.store = await relationalStore.getRdbStore(context, config);
      await ledger.initializeSchema();
      ledger.ready = true;
      ledger.reasonCode = 'AUDIT_READY';
      const verified = await ledger.verifyChain();
      if (!verified) {
        ledger.ready = false;
        ledger.blocked = true;
        ledger.reasonCode = 'AUDIT_CHAIN_INVALID';
      }
    } catch (error) {
      ledger.ready = false;
      ledger.blocked = true;
      ledger.reasonCode = `AUDIT_OPEN_FAILED:${LocalAuditLedger.errorCode(error)}`;
    }
    return ledger;
  }

  isReady(): boolean {
    return this.ready && !this.blocked;
  }

  isBlocked(): boolean {
    return this.blocked;
  }

  statusCode(): string {
    return this.reasonCode;
  }

  async health(): Promise<AuditHealth> {
    const head = await this.head();
    return {
      status: this.isReady() ? 'OK' : 'BLOCKED',
      chain_ok: this.isReady(),
      events: head.last_seq,
      last_event_hash: head.last_event_hash,
      reason_code: this.reasonCode
    };
  }

  append(input: AuditEventInput): Promise<AuditEvent> {
    return this.enqueueWrite((): Promise<AuditEvent> => {
      return this.appendInternal(input);
    });
  }

  recordProposedPermission(
    request: ActionPermissionRecord
  ): Promise<AuditEvent> {
    return this.enqueueWrite((): Promise<AuditEvent> => {
      return this.recordProposedPermissionInternal(request);
    });
  }

  transitionPermission(
    requestId: string,
    fromStatuses: string[],
    toStatus: string,
    eventType: string,
    payload: Record<string, Object>,
    receiptSha256: string = ''
  ): Promise<ActionPermissionRecord> {
    return this.enqueueWrite((): Promise<ActionPermissionRecord> => {
      const transition: PermissionTransitionInput = {
        request_id: requestId,
        from_statuses: fromStatuses,
        to_status: toStatus,
        event_type: eventType,
        payload: payload,
        receipt_sha256: receiptSha256
      };
      return this.transitionPermissionInternal(transition);
    });
  }

  async getPermission(
    requestId: string
  ): Promise<ActionPermissionRecord | null> {
    this.ensureStore();
    const store = this.store as relationalStore.RdbStore;
    const result = await store.querySql(
      'SELECT schema_version, request_id, task_id, task_revision, run_id, ' +
        'capability_id, effect_kind, adapter_id, args_sha256, scope_sha256, ' +
        'policy_version, policy_sha256, expires_at, status, created_at, ' +
        'updated_at, consumed_at, receipt_sha256 ' +
        'FROM audit_permissions WHERE request_id = ?',
      [requestId]
    );
    try {
      return result.goToNextRow() ?
        this.permissionFromResult(result) : null;
    } finally {
      result.close();
    }
  }

  async listEvents(limit: number = 2000): Promise<AuditEvent[]> {
    this.ensureStore();
    const store = this.store as relationalStore.RdbStore;
    const result = await store.querySql(
      'SELECT event_seq, schema_version, run_id, task_id, event_type, ' +
        'payload_json, prev_event_hash, event_hash, recorded_at FROM (' +
        'SELECT event_seq, schema_version, run_id, task_id, event_type, ' +
        'payload_json, prev_event_hash, event_hash, recorded_at ' +
        'FROM audit_events ORDER BY event_seq DESC LIMIT ?' +
        ') ORDER BY event_seq ASC',
      [Math.max(1, Math.min(limit, 2000))]
    );
    try {
      const events: AuditEvent[] = [];
      while (result.goToNextRow()) {
        events.push(this.eventFromResult(result));
      }
      return events;
    } finally {
      result.close();
    }
  }

  async verifyChain(): Promise<boolean> {
    try {
      const events = await this.listEvents(2000);
      if (!await AuditChain.verify(events)) {
        return false;
      }
      this.eventCount = events.length;
      const head = await this.head();
      if (head.last_seq > 0 && events.length === 0) {
        return false;
      }
      if (events.length > 0) {
        const last = events[events.length - 1];
        if (head.last_seq !== last.event_seq ||
          head.last_event_hash !== last.event_hash) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  async head(): Promise<AuditHead> {
    if (this.store === null) {
      return LocalAuditLedger.emptyHead();
    }
    const result = await this.store.querySql(
      'SELECT scope, last_seq, last_event_hash, updated_at ' +
        'FROM audit_heads WHERE scope = ?',
      [AUDIT_SCOPE]
    );
    try {
      if (!result.goToNextRow()) {
        return LocalAuditLedger.emptyHead();
      }
      return {
        scope: result.getString(result.getColumnIndex('scope')),
        last_seq: result.getLong(result.getColumnIndex('last_seq')),
        last_event_hash:
          result.getString(result.getColumnIndex('last_event_hash')),
        updated_at: result.getString(result.getColumnIndex('updated_at'))
      };
    } finally {
      result.close();
    }
  }

  private enqueueWrite<T>(task: () => Promise<T>): Promise<T> {
    const run = this.writeTail.then((): Promise<T> => {
      return task();
    });
    this.writeTail = run.then((): void => {
    }, (): void => {
    });
    return run;
  }

  private async appendInternal(input: AuditEventInput): Promise<AuditEvent> {
    this.ensureReady();
    const store = this.store as relationalStore.RdbStore;
    const transaction = await store.createTransaction();
    try {
      const event = await this.buildNextEventFromTransaction(
        transaction,
        input
      );
      this.assertPayloadSize(event.payload);
      await transaction.insert('audit_events', this.eventBucket(event));
      await transaction.insert(
        'audit_heads',
        this.headBucket(event.event_seq, event.event_hash),
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE
      );
      await transaction.commit();
      this.eventCount = event.event_seq;
      return event;
    } catch (error) {
      try {
        await transaction.rollback();
      } catch (_) {
      }
      throw LocalAuditLedger.normalizeError(error);
    }
  }

  private async recordProposedPermissionInternal(
    request: ActionPermissionRecord
  ): Promise<AuditEvent> {
    this.ensureReady();
    const store = this.store as relationalStore.RdbStore;
    const transaction = await store.createTransaction();
    try {
      const existing = await this.permissionFromTransaction(
        transaction,
        request.request_id
      );
      if (existing !== null) {
        throw new Error('AUDIT_PERMISSION_ALREADY_EXISTS');
      }
      await transaction.insert(
        'audit_permissions',
        this.permissionBucket(request)
      );
      const payload: Record<string, Object> = {
        'request_id': request.request_id,
        'capability_id': request.capability_id,
        'adapter_id': request.adapter_id,
        'task_revision': request.task_revision,
        'args_sha256': request.args_sha256,
        'scope_sha256': request.scope_sha256,
        'status': request.status
      };
      const input: AuditEventInput = {
        run_id: request.run_id,
        task_id: request.task_id,
        event_type: 'action_proposed',
        payload: payload
      };
      const event = await this.buildNextEventFromTransaction(
        transaction,
        input
      );
      this.assertPayloadSize(event.payload);
      await transaction.insert('audit_events', this.eventBucket(event));
      await transaction.insert(
        'audit_heads',
        this.headBucket(event.event_seq, event.event_hash),
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE
      );
      await transaction.commit();
      this.eventCount = event.event_seq;
      return event;
    } catch (error) {
      try {
        await transaction.rollback();
      } catch (_) {
      }
      throw LocalAuditLedger.normalizeError(error);
    }
  }

  private async transitionPermissionInternal(
    transition: PermissionTransitionInput
  ): Promise<ActionPermissionRecord> {
    this.ensureReady();
    const store = this.store as relationalStore.RdbStore;
    const transaction = await store.createTransaction();
    try {
      const request = await this.permissionFromTransaction(
        transaction,
        transition.request_id
      );
      if (request === null) {
        throw new Error('AUDIT_PERMISSION_NOT_FOUND');
      }
      if (transition.from_statuses.indexOf(request.status) < 0) {
        throw new Error(`AUDIT_PERMISSION_STATE:${request.status}`);
      }
      const now = new Date().toISOString();
      if (transition.to_status === PermissionStatus.CONSUMED &&
        request.expires_at.length > 0 &&
        Date.parse(request.expires_at) <= Date.now()) {
        throw new Error('AUDIT_PERMISSION_EXPIRED');
      }
      const consumedAt = transition.to_status === PermissionStatus.CONSUMED ?
        now : request.consumed_at;
      await transaction.execute(
        'UPDATE audit_permissions SET status = ?, updated_at = ?, ' +
          'consumed_at = ?, receipt_sha256 = ? WHERE request_id = ?',
        [
          transition.to_status,
          now,
          consumedAt,
          transition.receipt_sha256,
          transition.request_id
        ]
      );
      const input: AuditEventInput = {
        run_id: request.run_id,
        task_id: request.task_id,
        event_type: transition.event_type,
        payload: transition.payload
      };
      const event = await this.buildNextEventFromTransaction(
        transaction,
        input
      );
      this.assertPayloadSize(event.payload);
      await transaction.insert('audit_events', this.eventBucket(event));
      await transaction.insert(
        'audit_heads',
        this.headBucket(event.event_seq, event.event_hash),
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE
      );
      await transaction.commit();
      this.eventCount = event.event_seq;
      request.status = transition.to_status;
      request.updated_at = now;
      request.consumed_at = consumedAt;
      request.receipt_sha256 = transition.receipt_sha256;
      return request;
    } catch (error) {
      try {
        await transaction.rollback();
      } catch (_) {
      }
      throw LocalAuditLedger.normalizeError(error);
    }
  }

  private async buildNextEventFromTransaction(
    transaction: relationalStore.Transaction,
    input: AuditEventInput
  ): Promise<AuditEvent> {
    const recordedAt = new Date().toISOString();
    const head = await this.headFromTransaction(transaction);
    const event: AuditEvent = {
      schema_version: AUDIT_EVENT_SCHEMA,
      event_seq: head.last_seq + 1,
      run_id: input.run_id,
      task_id: input.task_id,
      event_type: input.event_type,
      payload: input.payload,
      prev_event_hash: head.last_event_hash,
      event_hash: '',
      recorded_at: recordedAt
    };
    event.event_hash = await AuditChain.computeEventHash(event);
    return event;
  }

  private eventBucket(event: AuditEvent): relationalStore.ValuesBucket {
    return {
      'event_seq': event.event_seq,
      'schema_version': event.schema_version,
      'run_id': event.run_id,
      'task_id': event.task_id,
      'event_type': event.event_type,
      'payload_json': CanonicalJson.stringify(event.payload),
      'prev_event_hash': event.prev_event_hash,
      'event_hash': event.event_hash,
      'recorded_at': event.recorded_at
    };
  }

  private permissionBucket(
    request: ActionPermissionRecord
  ): relationalStore.ValuesBucket {
    return {
      'schema_version': request.schema_version,
      'request_id': request.request_id,
      'task_id': request.task_id,
      'task_revision': request.task_revision,
      'run_id': request.run_id,
      'capability_id': request.capability_id,
      'effect_kind': request.effect_kind,
      'adapter_id': request.adapter_id,
      'args_sha256': request.args_sha256,
      'scope_sha256': request.scope_sha256,
      'policy_version': request.policy_version,
      'policy_sha256': request.policy_sha256,
      'expires_at': request.expires_at,
      'status': request.status,
      'created_at': request.created_at,
      'updated_at': request.updated_at,
      'consumed_at': request.consumed_at,
      'receipt_sha256': request.receipt_sha256
    };
  }

  private headBucket(
    lastSequence: number,
    lastEventHash: string
  ): relationalStore.ValuesBucket {
    return {
      'scope': AUDIT_SCOPE,
      'last_seq': lastSequence,
      'last_event_hash': lastEventHash,
      'updated_at': new Date().toISOString()
    };
  }

  private eventFromResult(result: relationalStore.ResultSet): AuditEvent {
    const payloadJson =
      result.getString(result.getColumnIndex('payload_json'));
    return {
      schema_version:
        result.getString(result.getColumnIndex('schema_version')),
      event_seq: result.getLong(result.getColumnIndex('event_seq')),
      run_id: result.getString(result.getColumnIndex('run_id')),
      task_id: result.getString(result.getColumnIndex('task_id')),
      event_type: result.getString(result.getColumnIndex('event_type')),
      payload: JSON.parse(payloadJson) as Record<string, Object>,
      prev_event_hash:
        result.getString(result.getColumnIndex('prev_event_hash')),
      event_hash: result.getString(result.getColumnIndex('event_hash')),
      recorded_at: result.getString(result.getColumnIndex('recorded_at'))
    };
  }

  private permissionFromResult(
    result: relationalStore.ResultSet
  ): ActionPermissionRecord {
    return {
      schema_version:
        result.getString(result.getColumnIndex('schema_version')),
      request_id: result.getString(result.getColumnIndex('request_id')),
      task_id: result.getString(result.getColumnIndex('task_id')),
      task_revision:
        result.getLong(result.getColumnIndex('task_revision')),
      run_id: result.getString(result.getColumnIndex('run_id')),
      capability_id:
        result.getString(result.getColumnIndex('capability_id')),
      effect_kind: result.getString(result.getColumnIndex('effect_kind')),
      adapter_id: result.getString(result.getColumnIndex('adapter_id')),
      args_sha256: result.getString(result.getColumnIndex('args_sha256')),
      scope_sha256: result.getString(result.getColumnIndex('scope_sha256')),
      policy_version:
        result.getString(result.getColumnIndex('policy_version')),
      policy_sha256:
        result.getString(result.getColumnIndex('policy_sha256')),
      expires_at: result.getString(result.getColumnIndex('expires_at')),
      status: result.getString(result.getColumnIndex('status')),
      created_at: result.getString(result.getColumnIndex('created_at')),
      updated_at: result.getString(result.getColumnIndex('updated_at')),
      consumed_at: result.getString(result.getColumnIndex('consumed_at')),
      receipt_sha256:
        result.getString(result.getColumnIndex('receipt_sha256'))
    };
  }

  private async headFromTransaction(
    transaction: relationalStore.Transaction
  ): Promise<AuditHead> {
    const result = await transaction.querySql(
      'SELECT scope, last_seq, last_event_hash, updated_at ' +
        'FROM audit_heads WHERE scope = ?',
      [AUDIT_SCOPE]
    );
    try {
      if (!result.goToNextRow()) {
        return LocalAuditLedger.emptyHead();
      }
      return {
        scope: result.getString(result.getColumnIndex('scope')),
        last_seq: result.getLong(result.getColumnIndex('last_seq')),
        last_event_hash:
          result.getString(result.getColumnIndex('last_event_hash')),
        updated_at: result.getString(result.getColumnIndex('updated_at'))
      };
    } finally {
      result.close();
    }
  }

  private async permissionFromTransaction(
    transaction: relationalStore.Transaction,
    requestId: string
  ): Promise<ActionPermissionRecord | null> {
    const result = await transaction.querySql(
      'SELECT schema_version, request_id, task_id, task_revision, run_id, ' +
        'capability_id, effect_kind, adapter_id, args_sha256, scope_sha256, ' +
        'policy_version, policy_sha256, expires_at, status, created_at, ' +
        'updated_at, consumed_at, receipt_sha256 ' +
        'FROM audit_permissions WHERE request_id = ?',
      [requestId]
    );
    try {
      return result.goToNextRow() ?
        this.permissionFromResult(result) : null;
    } finally {
      result.close();
    }
  }

  private async initializeSchema(): Promise<void> {
    const store = this.store as relationalStore.RdbStore;
    await store.executeSql(
      'CREATE TABLE IF NOT EXISTS audit_meta (' +
        'key TEXT PRIMARY KEY, value TEXT NOT NULL)'
    );
    await store.executeSql(
      'CREATE TABLE IF NOT EXISTS audit_events (' +
        'event_seq INTEGER PRIMARY KEY, ' +
        'schema_version TEXT NOT NULL, ' +
        'run_id TEXT NOT NULL, ' +
        'task_id TEXT NOT NULL, ' +
        'event_type TEXT NOT NULL, ' +
        'payload_json TEXT NOT NULL, ' +
        'prev_event_hash TEXT NOT NULL, ' +
        'event_hash TEXT NOT NULL UNIQUE, ' +
        'recorded_at TEXT NOT NULL)'
    );
    await store.executeSql(
      'CREATE TABLE IF NOT EXISTS audit_heads (' +
        'scope TEXT PRIMARY KEY, ' +
        'last_seq INTEGER NOT NULL, ' +
        'last_event_hash TEXT NOT NULL, ' +
        'updated_at TEXT NOT NULL)'
    );
    await store.executeSql(
      'CREATE TABLE IF NOT EXISTS audit_permissions (' +
        'schema_version TEXT NOT NULL, ' +
        'request_id TEXT PRIMARY KEY, ' +
        'task_id TEXT NOT NULL, ' +
        'task_revision INTEGER NOT NULL, ' +
        'run_id TEXT NOT NULL, ' +
        'capability_id TEXT NOT NULL, ' +
        'effect_kind TEXT NOT NULL, ' +
        'adapter_id TEXT NOT NULL, ' +
        'args_sha256 TEXT NOT NULL, ' +
        'scope_sha256 TEXT NOT NULL, ' +
        'policy_version TEXT NOT NULL, ' +
        'policy_sha256 TEXT NOT NULL, ' +
        'expires_at TEXT NOT NULL, ' +
        'status TEXT NOT NULL, ' +
        'created_at TEXT NOT NULL, ' +
        'updated_at TEXT NOT NULL, ' +
        'consumed_at TEXT NOT NULL, ' +
        'receipt_sha256 TEXT NOT NULL)'
    );
  }

  private assertPayloadSize(payload: Record<string, Object>): void {
    const payloadJson = CanonicalJson.stringify(payload);
    if (this.encoder.encodeInto(payloadJson).length > MAX_EVENT_BYTES) {
      throw new Error('AUDIT_EVENT_TOO_LARGE');
    }
  }

  private ensureStore(): void {
    if (this.store === null) {
      throw new Error('AUDIT_STORE_UNAVAILABLE');
    }
  }

  private ensureReady(): void {
    if (!this.isReady()) {
      throw new Error(this.reasonCode);
    }
    this.ensureStore();
  }

  private static emptyHead(): AuditHead {
    return {
      scope: AUDIT_SCOPE,
      last_seq: 0,
      last_event_hash: '',
      updated_at: ''
    };
  }

  private static errorCode(error: Object): string {
    const record = error as Record<string, Object>;
    const code = record['code'];
    return code === undefined ? 'UNKNOWN' : `${code}`;
  }

  private static normalizeError(error: Object): Error {
    if (error instanceof Error) {
      return error;
    }
    const record = error as Record<string, Object>;
    const message = record['message'];
    return new Error(
      message === undefined ?
        `AUDIT_ERROR:${LocalAuditLedger.errorCode(error)}` : `${message}`
    );
  }
}
