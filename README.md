# SAP GUI 內嵌 AI 聊天面板

在 SAP GUI for Windows 的交易畫面旁停靠一個 HTML 聊天面板的機制驗證。目前不接 LLM，只驗證面板本身。

## 內容

| 檔案 | 說明 |
| --- | --- |
| `src/zai_chat_panel_demo.abap` | 單一 report：docking container + `CL_GUI_HTML_VIEWER` + sapevent 來回 |

## 驗證的機制

1. `CL_GUI_DOCKING_CONTAINER` 停靠在選擇畫面右側
2. `CL_GUI_HTML_VIEWER` 顯示聊天 HTML
3. HTML 表單 → `sapevent` → ABAP handler → 重繪 HTML
4. Handler 內用 `DYNP_VALUES_READ` 讀取當下畫面欄位值（模擬帶入畫面上下文）

## 怎麼測

1. SE38 建立 `ZAI_CHAT_PANEL_DEMO`（可執行程式，`$TMP`），貼上原始碼、啟用、F8。
2. 選擇畫面右側應出現聊天面板與「面板已就緒」訊息。
3. 輸入文字送出，應看到自己的訊息與一則 Echo 回覆，內含畫面上的採購單號。
4. 修改左邊的採購單號，不按 Enter，直接再送一次訊息。回覆中的單號有跟著變，代表讀取當下畫面上下文成立。
5. 點「清除對話」，驗證連結型的 sapevent。

不需要自建 dynpro、GUI status 或 text element。

## 狀態與已知注意事項

這支程式尚未在實際 SAP 系統上執行驗證，以下是最可能需要調整的地方：

- **送出後沒反應或問題是空的**：表單欄位預期進 `query_table`，另有從 `postdata` 取值的備援。兩者都空時，把表單的 `method="post"` 改成 `get`。
- **採購單號顯示「讀取失敗」或舊值**：`DYNP_VALUES_READ` 在 system event 內可能讀不到。改法是把 `appl_event` 設為 `'X'`，並在 `AT SELECTION-SCREEN` 加上 `cl_gui_cfw=>dispatch( )`，改走 PAI 傳輸欄位。
- **中文亂碼或版面跑掉**：HTML 控制項可能仍使用舊 IE 引擎。在 SAP GUI 選項將 HTML 控制項改為 Edge (WebView2)。
- **回應為同步**：之後接上 LLM 時，HTTP 呼叫期間 GUI 會等待，沒有串流。

## 下一步

`lcl_chat->reply` 是接 LLM 的唯一位置：把 Echo 換成 `CL_HTTP_CLIENT` 呼叫內部 LLM gateway，並補上授權檢查與 prompt 稽核紀錄。
