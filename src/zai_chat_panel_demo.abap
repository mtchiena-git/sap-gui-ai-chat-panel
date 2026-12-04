*&---------------------------------------------------------------------*
*& Report ZAI_CHAT_PANEL_DEMO
*&---------------------------------------------------------------------*
*& 目的：驗證「SAP GUI 內嵌聊天面板」機制，不接 LLM
*&   1. Docking container 停靠在選擇畫面右側
*&   2. CL_GUI_HTML_VIEWER 顯示聊天 HTML
*&   3. HTML 表單 -> sapevent -> ABAP handler -> 重繪 HTML（來回）
*&   4. Handler 內讀取目前畫面欄位值（模擬「帶入畫面上下文」）
*&
*& 不需要自建 dynpro、GUI status 或 text element，貼進 SE38 啟用即可執行。
*&---------------------------------------------------------------------*
REPORT zai_chat_panel_demo.

PARAMETERS p_ebeln TYPE ebeln DEFAULT '4500012345'.

*----------------------------------------------------------------------*
CLASS lcl_chat DEFINITION FINAL.
  PUBLIC SECTION.
    METHODS init.

  PRIVATE SECTION.
    TYPES: BEGIN OF ty_msg,
             role TYPE c LENGTH 2,   " ME / AI
             text TYPE string,
           END OF ty_msg.

    DATA mo_dock  TYPE REF TO cl_gui_docking_container.
    DATA mo_html  TYPE REF TO cl_gui_html_viewer.
    DATA mt_msgs  TYPE STANDARD TABLE OF ty_msg WITH DEFAULT KEY.
    DATA mv_repid TYPE sy-repid.
    DATA mv_dynnr TYPE sy-dynnr.

    METHODS render.
    METHODS reply
      IMPORTING iv_question TYPE string.
    METHODS read_screen_field
      IMPORTING iv_name         TYPE clike
      RETURNING VALUE(rv_value) TYPE string.
    METHODS on_sapevent
      FOR EVENT sapevent OF cl_gui_html_viewer
      IMPORTING action query_table postdata.
ENDCLASS.

*----------------------------------------------------------------------*
CLASS lcl_chat IMPLEMENTATION.

  METHOD init.
    " PBO 每次都會進來，控制項只建一次
    CHECK mo_dock IS NOT BOUND.

    mv_repid = sy-repid.
    mv_dynnr = sy-dynnr.

    CREATE OBJECT mo_dock
      EXPORTING
        repid     = mv_repid
        dynnr     = mv_dynnr
        side      = cl_gui_docking_container=>dock_at_right
        extension = 380
      EXCEPTIONS
        OTHERS    = 1.
    IF sy-subrc <> 0.
      MESSAGE 'Docking container 建立失敗' TYPE 'S' DISPLAY LIKE 'E'.
      RETURN.
    ENDIF.

    CREATE OBJECT mo_html
      EXPORTING
        parent = mo_dock
      EXCEPTIONS
        OTHERS = 1.
    IF sy-subrc <> 0.
      MESSAGE 'HTML viewer 建立失敗' TYPE 'S' DISPLAY LIKE 'E'.
      RETURN.
    ENDIF.

    " 註冊 sapevent。appl_event = space -> system event：
    " 不觸發 PAI，handler 直接執行，畫面不會閃
    DATA lt_events TYPE cntl_simple_events.
    DATA ls_event  TYPE cntl_simple_event.
    ls_event-eventid    = cl_gui_html_viewer=>m_id_sapevent.
    ls_event-appl_event = space.
    APPEND ls_event TO lt_events.

    mo_html->set_registered_events(
      EXPORTING
        events = lt_events
      EXCEPTIONS
        OTHERS = 1 ).

    SET HANDLER on_sapevent FOR mo_html.

    APPEND VALUE #( role = 'AI'
                    text = `面板已就緒。輸入任何文字，我會原樣回覆並附上畫面上的採購單號。` )
           TO mt_msgs.
    render( ).
  ENDMETHOD.

  METHOD on_sapevent.
    DATA lv_question TYPE string.

    CASE action.
      WHEN 'SEND'.
        " 表單欄位會進 query_table（name / value）
        LOOP AT query_table INTO DATA(ls_query).
          IF to_upper( ls_query-name ) = 'Q'.
            lv_question = ls_query-value.
            EXIT.
          ENDIF.
        ENDLOOP.

        " 備援：若 query_table 是空的，改從 postdata 取 q=...
        IF lv_question IS INITIAL.
          DATA lv_post TYPE string.
          LOOP AT postdata INTO DATA(ls_post).
            lv_post = lv_post && ls_post.
          ENDLOOP.
          IF lv_post CS 'q='.
            DATA(lv_pos) = sy-fdpos + 2.
            lv_question = lv_post+lv_pos.
          ENDIF.
        ENDIF.

        CONDENSE lv_question.
        IF lv_question IS INITIAL.
          RETURN.
        ENDIF.

        APPEND VALUE #( role = 'ME' text = lv_question ) TO mt_msgs.
        reply( lv_question ).

      WHEN 'CLEAR'.
        CLEAR mt_msgs.
        APPEND VALUE #( role = 'AI' text = `對話已清除。` ) TO mt_msgs.

      WHEN OTHERS.
        RETURN.
    ENDCASE.

    render( ).
    cl_gui_cfw=>flush( EXCEPTIONS OTHERS = 1 ).
  ENDMETHOD.

  METHOD reply.
    " 之後接 LLM 的位置：把這段換成 CL_HTTP_CLIENT 呼叫 gateway 即可
    DATA(lv_ebeln) = read_screen_field( 'P_EBELN' ).

    APPEND VALUE #(
      role = 'AI'
      text = |Echo：{ iv_question }\n| &&
             |畫面上下文：採購單 { lv_ebeln }\n| &&
             |使用者 { sy-uname }，時間 { sy-uzeit TIME = ISO }| )
      TO mt_msgs.
  ENDMETHOD.

  METHOD read_screen_field.
    " System event 不會做 PAI 欄位傳輸，所以 p_ebeln 變數可能是舊值。
    " 用 DYNP_VALUES_READ 直接讀使用者當下在畫面上打的值。
    DATA lt_fields TYPE STANDARD TABLE OF dynpread WITH DEFAULT KEY.
    DATA ls_field  TYPE dynpread.

    ls_field-fieldname = iv_name.
    APPEND ls_field TO lt_fields.

    CALL FUNCTION 'DYNP_VALUES_READ'
      EXPORTING
        dyname     = mv_repid
        dynumb     = mv_dynnr
      TABLES
        dynpfields = lt_fields
      EXCEPTIONS
        OTHERS     = 1.

    IF sy-subrc = 0.
      READ TABLE lt_fields INTO ls_field INDEX 1.
      rv_value = ls_field-fieldvalue.
    ELSE.
      rv_value = `(讀取失敗)`.
    ENDIF.
  ENDMETHOD.

  METHOD render.
    DATA lv_body TYPE string.

    LOOP AT mt_msgs INTO DATA(ls_msg).
      " 使用者輸入一律 escape，避免 HTML/script 注入
      DATA(lv_text) = escape( val = ls_msg-text format = cl_abap_format=>e_html_text ).
      REPLACE ALL OCCURRENCES OF cl_abap_char_utilities=>newline IN lv_text WITH `<br>`.

      IF ls_msg-role = 'ME'.
        lv_body = lv_body && |<div class="row r"><span class="b me">{ lv_text }</span></div>|.
      ELSE.
        lv_body = lv_body && |<div class="row"><span class="b ai">{ lv_text }</span></div>|.
      ENDIF.
    ENDLOOP.

    " CSS 刻意寫得很保守，舊 IE 引擎與 Edge (WebView2) 都能顯示
    DATA(lv_html) =
      `<html><head><style>` &&
      `body{font-family:"Microsoft JhengHei",Segoe UI,sans-serif;font-size:13px;margin:0;padding:8px 8px 96px 8px;background:#f5f6f7;}` &&
      `.row{margin:6px 0;overflow:hidden;}` &&
      `.r{text-align:right;}` &&
      `.b{display:inline-block;padding:6px 10px;max-width:85%;text-align:left;line-height:1.5;}` &&
      `.me{background:#d1e8ff;color:#0a3d6b;}` &&
      `.ai{background:#ffffff;border:1px solid #d9d9d9;color:#222;}` &&
      `#bar{position:fixed;left:0;right:0;bottom:0;background:#fff;border-top:1px solid #ccc;padding:8px;}` &&
      `#q{width:100%;box-sizing:border-box;padding:6px;font-size:13px;margin-bottom:6px;}` &&
      `</style></head>` &&
      `<body onload="window.scrollTo(0,document.body.scrollHeight);document.getElementById('q').focus();">` &&
      lv_body &&
      `<div id="bar">` &&
      `<form method="post" action="sapevent:SEND">` &&
      `<input type="text" id="q" name="q" autocomplete="off">` &&
      `<input type="submit" value="送出"> ` &&
      `<a href="sapevent:CLEAR">清除對話</a>` &&
      `</form></div>` &&
      `</body></html>`.

    " string -> char255 table
    DATA lt_html TYPE STANDARD TABLE OF w3html WITH DEFAULT KEY.
    DATA ls_html TYPE w3html.
    DATA lv_off  TYPE i.
    DATA lv_len  TYPE i.
    DATA lv_take TYPE i.

    lv_len = strlen( lv_html ).
    WHILE lv_off < lv_len.
      lv_take = nmin( val1 = 255 val2 = lv_len - lv_off ).
      ls_html-line = lv_html+lv_off(lv_take).
      APPEND ls_html TO lt_html.
      lv_off = lv_off + lv_take.
    ENDWHILE.

    DATA lv_url TYPE c LENGTH 255.

    mo_html->load_data(
      EXPORTING
        type         = 'text'
        subtype      = 'html'
      IMPORTING
        assigned_url = lv_url
      CHANGING
        data_table   = lt_html
      EXCEPTIONS
        OTHERS       = 1 ).
    IF sy-subrc <> 0.
      MESSAGE 'HTML load_data 失敗' TYPE 'S' DISPLAY LIKE 'E'.
      RETURN.
    ENDIF.

    mo_html->show_url(
      EXPORTING
        url    = lv_url
      EXCEPTIONS
        OTHERS = 1 ).
  ENDMETHOD.

ENDCLASS.

*----------------------------------------------------------------------*
DATA go_chat TYPE REF TO lcl_chat.

INITIALIZATION.
  " 不用維護 text element 也能有欄位標籤
  %_p_ebeln_%_app_%-text = '採購單號（模擬畫面上下文）'.
  CREATE OBJECT go_chat.

AT SELECTION-SCREEN OUTPUT.
  go_chat->init( ).

START-OF-SELECTION.
  MESSAGE '這支程式只驗證面板機制，請在選擇畫面右側操作聊天面板' TYPE 'S'.
