import type { Limiter } from './types.ts';
import { APIError } from './response.ts';

export async function enforceLimit(limiter: Limiter, key: string): Promise<void> {
  if (!(await limiter.limit({ key })).success) throw new APIError(429, 'rate_limited', true, 60);
}
