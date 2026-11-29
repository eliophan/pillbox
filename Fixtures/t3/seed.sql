-- Rows for Fixtures/home's T3 Code database. Times are relative to the fixture clock, 2026-11-29T10:00:00Z.
INSERT INTO projection_projects VALUES ('p-atlas','atlas','/Users/dev/atlas','[]','2026-11-20T00:00:00.000Z','2026-11-20T00:00:00.000Z',NULL);
INSERT INTO projection_projects VALUES ('p-ledger','ledger','/Users/dev/ledger','[]','2026-11-20T00:00:00.000Z','2026-11-20T00:00:00.000Z',NULL);
INSERT INTO projection_projects VALUES ('p-harbor','harbor','/Users/dev/harbor','[]','2026-11-20T00:00:00.000Z','2026-11-20T00:00:00.000Z',NULL);

-- Claude thread, working.
INSERT INTO orchestration_v2_projection_threads VALUES ('fx-working','p-harbor','Migrate the billing webhooks','claudeAgent','full-access','default','provider-thread:provider:claudeAgent:native-thread:pending%3Afx-working','2026-11-29T09:20:00.000Z','2026-11-29T09:58:00.000Z',NULL,NULL,'{}','claudeAgent');
INSERT INTO orchestration_v2_projection_runs VALUES ('fx-working-r1','fx-working',1,'claudeAgent',NULL,'running','2026-11-29T09:41:00.000Z',NULL,'{}','claudeAgent');
INSERT INTO orchestration_v2_projection_provider_threads (provider_thread_id,thread_id,provider,status,updated_at,payload_json) VALUES
  ('provider-thread:provider:claudeAgent:native-thread:pending%3Afx-working','fx-working','claudeAgent','active','2026-11-29T09:58:00.000Z','{"nativeThreadRef":{"driver":"claudeAgent","nativeId":"0000bbbb-0000-4000-8000-000000000003","strength":"strong"}}');

-- Codex thread, waiting on an approval.
INSERT INTO orchestration_v2_projection_threads VALUES ('fx-approval','p-ledger','Rotate the signing keys','codex','full-access','default','provider-thread:provider:codex:native-thread:pending%3Afx-approval','2026-11-29T09:00:00.000Z','2026-11-29T09:55:00.000Z',NULL,NULL,'{}','codex');
INSERT INTO orchestration_v2_projection_runs VALUES ('fx-approval-r1','fx-approval',1,'codex',NULL,'running','2026-11-29T09:50:00.000Z',NULL,'{}','codex');
INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('fx-approval-q1','fx-approval','n1',NULL,'command','pending','2026-11-29T09:55:00.000Z',NULL,'{}');
INSERT INTO orchestration_v2_projection_provider_threads (provider_thread_id,thread_id,provider,status,updated_at,payload_json) VALUES
  ('provider-thread:provider:codex:native-thread:pending%3Afx-approval','fx-approval','codex','active','2026-11-29T09:55:00.000Z','{"nativeThreadRef":{"driver":"codex","nativeId":"0000aaaa-0000-7000-8000-000000000004","strength":"strong"}}');

-- Claude thread, waiting on a question.
INSERT INTO orchestration_v2_projection_threads VALUES ('fx-input','p-atlas','Pick a queue for retries','claudeAgent','full-access','default',NULL,'2026-11-29T08:30:00.000Z','2026-11-29T09:57:00.000Z',NULL,NULL,'{}','claudeAgent');
INSERT INTO orchestration_v2_projection_runs VALUES ('fx-input-r1','fx-input',1,'claudeAgent',NULL,'running','2026-11-29T09:30:00.000Z',NULL,'{}','claudeAgent');
INSERT INTO orchestration_v2_projection_runtime_requests VALUES ('fx-input-q1','fx-input','n1',NULL,'user_input','pending','2026-11-29T09:57:00.000Z',NULL,'{}');

-- Codex thread, finished and not yet visited.
INSERT INTO orchestration_v2_projection_threads VALUES ('fx-done','p-ledger','Add the CSV export','codex','full-access','default',NULL,'2026-11-29T08:00:00.000Z','2026-11-29T09:30:00.000Z',NULL,NULL,'{}','codex');
INSERT INTO orchestration_v2_projection_runs VALUES ('fx-done-r1','fx-done',1,'codex',NULL,'completed','2026-11-29T09:10:00.000Z','2026-11-29T09:30:00.000Z','{}','codex');

-- Excluded: archived, settled, delegated.
INSERT INTO orchestration_v2_projection_threads VALUES ('fx-archived','p-atlas','Old spike','claudeAgent','full-access','default',NULL,'2026-11-29T07:00:00.000Z','2026-11-29T09:00:00.000Z','2026-11-29T09:10:00.000Z',NULL,'{}','claudeAgent');
INSERT INTO orchestration_v2_projection_runs VALUES ('fx-archived-r1','fx-archived',1,'claudeAgent',NULL,'running','2026-11-29T09:00:00.000Z',NULL,'{}','claudeAgent');
INSERT INTO orchestration_v2_projection_threads VALUES ('fx-settled','p-atlas','Closed out','claudeAgent','full-access','default',NULL,'2026-11-29T07:00:00.000Z','2026-11-29T09:00:00.000Z',NULL,NULL,'{"settledAt":"2026-11-29T09:10:00.000Z"}','claudeAgent');
INSERT INTO orchestration_v2_projection_runs VALUES ('fx-settled-r1','fx-settled',1,'claudeAgent',NULL,'running','2026-11-29T09:00:00.000Z',NULL,'{}','claudeAgent');
INSERT INTO orchestration_v2_projection_threads VALUES ('fx-delegated','p-atlas','Delegated helper','claudeAgent','full-access','default',NULL,'2026-11-29T07:00:00.000Z','2026-11-29T09:00:00.000Z',NULL,NULL,'{"delegatedFrom":{"threadId":"fx-working"}}','claudeAgent');
INSERT INTO orchestration_v2_projection_runs VALUES ('fx-delegated-r1','fx-delegated',1,'claudeAgent',NULL,'running','2026-11-29T09:00:00.000Z',NULL,'{}','claudeAgent');
