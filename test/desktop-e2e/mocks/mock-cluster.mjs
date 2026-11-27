import { startDeepSeekMock } from './deepseek-mock.mjs';
import { startMediaMock } from './media-mock.mjs';
import { startMonidMock } from './monid-mock.mjs';
import { startTikHubMock } from './tikhub-mock.mjs';
import { startYouTubeRssMock } from './youtube-rss-mock.mjs';

export async function startMockCluster() {
  const [monid, tikhub, youtubeRss, deepseek, media] = await Promise.all([
    startMonidMock(),
    startTikHubMock(),
    startYouTubeRssMock(),
    startDeepSeekMock(),
    startMediaMock(),
  ]);

  const baseUrls = {
    monid: monid.baseUrl,
    tikhub: tikhub.baseUrl,
    youtubeRss: youtubeRss.baseUrl,
    deepseek: deepseek.baseUrl,
    media: media.baseUrl,
  };

  const env = {
    MONID_API_BASE: monid.baseUrl,
    TIKHUB_API_BASE: tikhub.baseUrl,
    YOUTUBE_RSS_BASE: youtubeRss.baseUrl,
    DEEPSEEK_API_BASE: deepseek.baseUrl,
    OPENAI_API_BASE: deepseek.baseUrl,
    MEDIA_MOCK_BASE: media.baseUrl,
    INCHWISE_MOCK_CLUSTER: '1',
    MONID_API_KEY: 'monid_mock_placeholder_0001',
    TIKHUB_API_KEY: 'tikhub_mock_placeholder_0001',
    DEEPSEEK_API_KEY: 'sk-mock-placeholder-0001',
  };

  const mocks = {
    monid,
    tikhub,
    youtubeRss,
    deepseek,
    media,
  };

  return {
    baseUrls,
    env,
    mocks,
    resetAll() {
      monid.reset();
      tikhub.reset();
      youtubeRss.reset();
      deepseek.reset();
      media.reset();
    },
    async close() {
      await Promise.all([
        monid.close(),
        tikhub.close(),
        youtubeRss.close(),
        deepseek.close(),
        media.close(),
      ]);
    },
  };
}
