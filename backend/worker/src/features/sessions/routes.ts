import type { Env } from '../../platform/types.ts';
import { APIError, json } from '../../platform/response.ts';
import { clientKey } from '../../platform/client-key.ts';
import { enforceLimit } from '../../platform/rate-limit.ts';
import { issueSession } from './session.ts';

export async function sessionRoute(request: Request, env: Env): Promise<Response> {
  if (env.PUBLIC_IMPORT_ENABLED !== 'true' || request.method !== 'POST' || new URL(request.url).search) {
    throw new APIError(400, 'invalid_request');
  }
  await enforceLimit(env.PACK_LIMIT, clientKey(request));
  return json(await issueSession(env.ACCESS_KEY));
}
