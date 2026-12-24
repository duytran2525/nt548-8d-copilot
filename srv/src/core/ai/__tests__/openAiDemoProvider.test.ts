import axios, { type AxiosInstance } from 'axios';
import { resolveChatProvider } from '../providerFactory';
import { OpenAICompatibleLlmProvider } from '../openAiCompatibleProvider';

const original = process.env;
const post = jest.fn();
beforeEach(() => {
    process.env = {
        ...original,
        EIGHTD_OPENAI_DEMO: 'true', OPENAI_API_KEY: 'fake-value', OPENAI_MODEL: 'gpt-test',
        LOCAL_LLM_URL: 'http://localhost:11434/v1', OPENAI_BASE_URL: 'https://example.invalid',
        LOCAL_LLM_KEY: 'local-only', DEEPSEEK_API_KEY: 'unused',
    };
    jest.spyOn(axios, 'create').mockReturnValue({ post } as unknown as AxiosInstance);
});
afterEach(() => {
    jest.restoreAllMocks();
    post.mockReset();
    process.env = original;
});

test('demo pins its endpoint and model and hides upstream error details', async () => {
    post.mockRejectedValueOnce({ response: { status: 401, data: { error: { message: 'fake-value' } } } });
    const { provider } = resolveChatProvider();
    expect(axios.create).toHaveBeenCalledWith(expect.objectContaining({
        baseURL: 'https://api.openai.com/v1', maxRedirects: 0,
    }));
    await expect(provider!.complete([{ role: 'user', content: 'test' }], {
        model: 'override', max_tokens: 100,
    })).rejects.toThrow(/^OpenAI request failed \(401\)$/);
    const [endpoint, payload, options] = post.mock.calls[0];
    expect(endpoint).toBe('/chat/completions');
    expect(payload).toMatchObject({ model: 'gpt-test', max_completion_tokens: 100, store: false });
    expect(payload).not.toHaveProperty('max_tokens');
    expect(options.headers.Authorization).toBe('Bearer fake-value');
});

test('custom endpoints never inherit the OpenAI credential', async () => {
    delete process.env.LOCAL_LLM_KEY;
    post.mockResolvedValueOnce({ data: { choices: [{ message: { content: 'done' } }] } });
    await new OpenAICompatibleLlmProvider().complete([{ role: 'user', content: 'test' }], { model: 'local' });
    expect(post.mock.calls[0][2].headers.Authorization).toBe('Bearer ollama');
});
