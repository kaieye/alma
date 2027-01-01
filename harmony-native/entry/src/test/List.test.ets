import pairingLinkTest from './pairing/PairingLinkTest';
import relayCryptoTest from './relay/RelayCryptoTest';
import threadLedgerTest from './ledger/ThreadLedgerTest';
import messageReplyTest from './chat/MessageReplyTest';
import sendOutboxTest from './chat/SendOutboxTest';
import chatTextStreamTest from './chat/ChatTextStreamTest';
import markdownSplitterTest from './markdown/MarkdownSplitterTest';
import inlineMarkdownTest from './markdown/InlineMarkdownTest';
import utf8Test from './markdown/Utf8Test';
import innerFrameTest from './relay/InnerFrameTest';
import threadGroupingTest from './threads/ThreadGroupingTest';
import chatDaysTest from './threads/ChatDaysTest';
import chatSortTest from './threads/ChatSortTest';
import tableParserTest from './markdown/TableParserTest';
import deviceIdentityTest from './pairing/DeviceIdentityTest';
import deepLinkTest from './pairing/DeepLinkTest';
import deepLinkParseTest from './pairing/DeepLinkParseTest';
import pairingStoreDecodeTest from './pairing/PairingStoreDecodeTest';
import pairingReplacedTest from './pairing/PairingReplacedTest';
import speechTextTest from './speech/SpeechTextTest';
import notificationsTest from './platform/NotificationsTest';
import markdownExtrasTest from './markdown/MarkdownExtrasTest';
import messagePartsTest from './markdown/MessagePartsTest';
import herdrModelTest from './herdr/HerdrModelTest';
import agentDockChangesTest from './herdr/AgentDockChangesTest';
import agentDockOutputsTest from './herdr/AgentDockOutputsTest';
import terminalScreenTest from './herdr/TerminalScreenTest';
import handoffTest from './handoff/HandoffTest';
import appearanceTest from './design/AppearanceTest';
import terminalPrefsTest from './design/TerminalPrefsTest';
import connectionLogTest from './logging/ConnectionLogTest';
import appSettingsTest from './settings/AppSettingsTest';
import base64Test from './images/Base64Test';
import workspaceModelsTest from './workspace/WorkspaceModelsTest';
import browserModelsTest from './workspace/BrowserModelsTest';
import terminalEmulatorTest from './workspace/TerminalEmulatorTest';
import boardsTest from './boards/BoardsTest';
import personalTest from './personal/PersonalModelsTest';
import personalParityTest from './personal/PersonalParityTest';
import leadTest from './lead/LeadTest';
import legionTest from './legion/LegionTest';

/**
 * Local unit test list (`*.ets` under `src/test`), run on the host target with
 * `hvigorw test -p module=entry@default` — no phone needed.
 *
 * Hypium registers suites by *calling* `describe` at module load. Wrapping a
 * suite's `describe` inside an `it` body registers nothing and the run reports
 * one unexecuted case, so the suites are called here at the top level.
 *
 * `RelayCryptoTest` needs the native `util`/`cryptoFramework` modules, which the
 * host previewer does not ship, so it only passes on a device. Run the two
 * suites separately when reading the result: `PairingLink` is the one that must
 * be green on the previewer.
 */
export default function testsuite() {
  pairingLinkTest();
  relayCryptoTest();
  threadLedgerTest();
  messageReplyTest();
  sendOutboxTest();
  chatTextStreamTest();
  markdownSplitterTest();
  inlineMarkdownTest();
  utf8Test();
  innerFrameTest();
  threadGroupingTest();
  chatDaysTest();
  chatSortTest();
  tableParserTest();
  deviceIdentityTest();
  deepLinkTest();
  deepLinkParseTest();
  pairingStoreDecodeTest();
  pairingReplacedTest();
  speechTextTest();
  notificationsTest();
  markdownExtrasTest();
  messagePartsTest();
  herdrModelTest();
  agentDockChangesTest();
  agentDockOutputsTest();
  terminalScreenTest();
  handoffTest();
  appearanceTest();
  terminalPrefsTest();
  connectionLogTest();
  appSettingsTest();
  base64Test();
  workspaceModelsTest();
  browserModelsTest();
  terminalEmulatorTest();
  boardsTest();
  personalTest();
  personalParityTest();
  leadTest();
  legionTest();
}
