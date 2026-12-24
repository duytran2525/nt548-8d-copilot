import fs from 'node:fs';
import path from 'node:path';
import { complete } from '../../../core/ai/llmClient';
import { mapCase } from '../caseMapper';
import { analyzeOpenAiDemo } from '../openAiDemo';
import { DISCIPLINE_CODES } from '../types';

jest.mock('../../../core/ai/llmClient', () => ({ complete: jest.fn() }));

const context = mapCase(JSON.parse(fs.readFileSync(
    path.resolve(__dirname, '../../../../../mock-data/clean/case-8D-10048412.json'), 'utf8',
)));
const disciplines = DISCIPLINE_CODES.map((code, i) => ({
    code, sequence: i + 1, title: code, content: 'Check the affected batch', summary: 'Draft ' + code,
    actionItems: [], sources: ['header.symptomShortText'], confidence: 0.5, dataBacked: false, data: {},
}));
const original = process.env.OPENAI_MODEL;
beforeEach(() => {
    process.env.OPENAI_MODEL = 'gpt-test';
    jest.clearAllMocks();
});
afterEach(() => {
    if (original === undefined) delete process.env.OPENAI_MODEL;
    else process.env.OPENAI_MODEL = original;
});

test('one request, selected facts only, with usage and all eight drafts', async () => {
    const mock = jest.mocked(complete);
    mock.mockResolvedValueOnce({
        content: JSON.stringify({ internalSummary: 'Check', customerSummary: null, disciplines }),
        finishReason: 'stop', usage: { promptTokens: 12, completionTokens: 27, totalTokens: 39 },
    });
    const outcome = await analyzeOpenAiDemo(context, Date.now());
    expect(mock).toHaveBeenCalledTimes(1);
    const [messages, options] = mock.mock.calls[0];
    expect(options).toMatchObject({ model: 'gpt-test', max_tokens: 4800 });
    const facts = JSON.parse(String(messages[1].content));
    expect(Object.keys(facts)).toEqual(['origin', 'header', 'product']);
    expect(facts.header).not.toHaveProperty('referenceNumber');
    expect(outcome.tokensUsed).toBe(39);
    expect(outcome.result.disciplines.map(d => d.code)).toEqual(DISCIPLINE_CODES);
});

test.each([
    '{',
    JSON.stringify({ disciplines: disciplines.slice(1) }),
    JSON.stringify({ disciplines: [disciplines[1], ...disciplines.slice(1)] }),
    JSON.stringify({ disciplines: [{ ...disciplines[0], content: ' ' }, ...disciplines.slice(1)] }),
])('rejects malformed or incomplete drafts before filling placeholders %#', async content => {
    jest.mocked(complete).mockResolvedValueOnce({ content, finishReason: 'stop' });
    await expect(analyzeOpenAiDemo(context, Date.now())).rejects.toMatchObject({ code: 502 });
});
