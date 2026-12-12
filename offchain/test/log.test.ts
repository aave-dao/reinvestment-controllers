import {HttpRequestError} from 'viem';
import {describe, expect, it} from 'vitest';
import {describeError} from '../src/log.js';

describe('describeError', () => {
  it('leaves the RPC URL out of viem errors', () => {
    const error = new HttpRequestError({url: 'https://rpc.example/v2/secret', status: 500});
    expect(error.message).toContain('secret');
    expect(describeError(error)).not.toContain('secret');
  });

  it('keeps the message of other errors', () => {
    expect(describeError(new Error('boom'))).toBe('boom');
  });
});
