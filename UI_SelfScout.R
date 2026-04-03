selfscout_ui <- function() {
  fluidPage(
    tags$head(
      tags$title("SelfScout Baseball"),
      tags$meta(name = "viewport", content = "width=device-width, initial-scale=1"),
      tags$meta(name = "theme-color", content = "#0a0d11"),
      tags$meta(name = "apple-mobile-web-app-capable", content = "yes"),
      tags$meta(name = "apple-mobile-web-app-status-bar-style", content = "black-translucent"),
      tags$meta(name = "apple-mobile-web-app-title", content = "SelfScout Baseball"),
      tags$link(rel = "manifest", href = "manifest.webmanifest"),
      tags$link(rel = "icon", type = "image/png", sizes = "192x192", href = "icons/icon-192.png"),
      tags$link(rel = "icon", type = "image/png", sizes = "512x512", href = "icons/icon-512.png"),
      tags$link(rel = "apple-touch-icon", href = "icons/apple-touch-icon.png"),
      tags$script(
        HTML(
          "(function() {
            if (!('serviceWorker' in navigator)) return;
            window.addEventListener('load', function() {
              navigator.serviceWorker.register('service-worker.js', { scope: './' }).catch(function(err) {
                console.warn('SelfScout service worker registration failed:', err);
              });
            });
          })();"
        )
      ),
      tags$style(
        HTML(
          "
          html, body { min-height: 100%; }
          body {
            background: #0a0d11;
            color: #e8edf2;
            position: relative;
          }
          body::before {
            content: '';
            position: fixed;
            inset: 0;
            z-index: -2;
            pointer-events: none;
            background:
              linear-gradient(122deg, rgba(255, 255, 255, 0.14) 0%, rgba(255, 255, 255, 0.04) 32%, rgba(0, 0, 0, 0.44) 100%),
              repeating-linear-gradient(30deg, #1f252d 0 2px, transparent 2px 18px),
              repeating-linear-gradient(90deg, #182028 0 2px, transparent 2px 18px),
              repeating-linear-gradient(150deg, #10171e 0 2px, transparent 2px 18px),
              radial-gradient(circle at 22% 18%, rgba(183, 202, 220, 0.30) 0%, rgba(86, 102, 118, 0.10) 34%, rgba(8, 11, 15, 0.90) 76%);
            background-size: auto, 54px 94px, 54px 94px, 54px 94px, auto;
            filter: contrast(116%) saturate(88%);
          }
          body::after {
            content: '';
            position: fixed;
            inset: 0;
            z-index: -1;
            pointer-events: none;
            background:
              radial-gradient(circle at 50% -10%, rgba(255, 255, 255, 0.18), rgba(255, 255, 255, 0.02) 36%, transparent 46%),
              linear-gradient(180deg, rgba(3, 4, 6, 0.05) 0%, rgba(3, 4, 6, 0.62) 74%, rgba(3, 4, 6, 0.82) 100%);
          }
          .selfscout-wrap { max-width: 1200px; margin: 0 auto; position: relative; z-index: 1; }
          .selfscout-auth {
            max-width: 520px;
            margin: 30px auto;
            padding: 14px 16px 12px 16px;
            border: 1px solid #2f3944;
            border-radius: 10px;
            background: rgba(11, 15, 20, 0.82);
            box-shadow: 0 10px 28px rgba(0, 0, 0, 0.42);
          }
          .selfscout-title { margin-bottom: 4px; color: #edf4fb; text-shadow: 0 1px 0 rgba(0, 0, 0, 0.34); }
          .selfscout-subtitle { color: #aebbc9; margin-bottom: 20px; }
          .selfscout-auth .nav-tabs > li > a { color: #d6e0eb; }
          .selfscout-auth .nav-tabs > li.active > a,
          .selfscout-auth .nav-tabs > li.active > a:focus,
          .selfscout-auth .nav-tabs > li.active > a:hover {
            color: #0f1821;
            font-weight: 700;
          }
          .selfscout-auth-nav {
            display: flex;
            gap: 8px;
            margin-bottom: 12px;
            flex-wrap: wrap;
          }
          .selfscout-auth-nav .btn {
            min-width: 120px;
            font-weight: 700;
          }
          .selfscout-auth-page {
            border-top: 1px solid #2f3944;
            padding-top: 10px;
          }
          .selfscout-topbar { display: flex; justify-content: space-between; align-items: center; margin-bottom: 14px; }
          .selfscout-user { font-weight: 600; margin-right: 12px; }
          .selfscout-top-actions { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; justify-content: flex-end; }
          .selfscout-workspace-select { min-width: 230px; }
          .selfscout-workspace-select .form-group { margin-bottom: 0; }
          .selfscout-workspace-select .control-label { font-size: 11px; margin-bottom: 2px; }
          .selfscout-workspace-status {
            width: 100%;
            font-size: 12px;
            color: #bfd0e0;
            text-align: right;
            margin-top: -2px;
          }
          .selfscout-workspace-banner {
            margin-bottom: 12px;
            padding: 10px 12px;
            border-left: 4px solid #1f5a96;
            background: #eef4fb;
            color: #1f2f40;
            border-radius: 3px;
            font-size: 13px;
            font-weight: 600;
          }
          .selfscout-main-btn { width: 100%; padding: 20px 14px; margin-bottom: 14px; font-weight: 700; }
          .main-screen-shell {
            position: relative;
            border: 1px solid #d3d9df;
            border-radius: 12px;
            background:
              linear-gradient(132deg, rgba(255, 255, 255, 0.99) 0%, rgba(247, 249, 251, 0.99) 62%, rgba(241, 244, 247, 0.99) 100%),
              radial-gradient(circle at 1px 1px, rgba(95, 108, 120, 0.08) 1px, transparent 1.25px);
            background-size: auto, 18px 16px;
            padding: 14px 14px 12px 14px;
            box-shadow: 0 14px 30px rgba(63, 74, 84, 0.12);
            color: #2d3640;
            overflow: hidden;
          }
          .main-screen-shell::after {
            content: '';
            position: absolute;
            top: -70px;
            right: -90px;
            width: 240px;
            height: 240px;
            border-radius: 50%;
            background: radial-gradient(circle, rgba(118, 132, 145, 0.24) 0%, rgba(118, 132, 145, 0.05) 62%, transparent 72%);
            pointer-events: none;
          }
          .main-screen-hero {
            position: relative;
            z-index: 1;
            border: 1px solid #9ca6b0;
            border-radius: 10px;
            background: linear-gradient(118deg, #5e6873 0%, #77828d 56%, #98a2ac 100%);
            color: #f6f9fc;
            padding: 14px 16px;
            margin-bottom: 12px;
            box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.18);
          }
          .main-screen-hero-title {
            margin: 0 0 5px 0;
            font-size: 24px;
            line-height: 1.1;
            font-weight: 800;
            letter-spacing: 0.2px;
            color: #fcfdff;
          }
          .main-screen-hero-subtitle {
            margin: 0;
            font-size: 13px;
            line-height: 1.35;
            color: #eaf0f7;
            font-weight: 600;
          }
          .main-screen-grid {
            position: relative;
            z-index: 1;
            display: grid;
            grid-template-columns: repeat(2, minmax(0, 1fr));
            gap: 10px;
          }
          .main-screen-card {
            border: 1px solid #d4dbe2;
            border-radius: 10px;
            background: rgba(252, 253, 255, 0.97);
            padding: 10px 10px 9px 10px;
            box-shadow: 0 5px 14px rgba(68, 79, 90, 0.10);
            color: #28323d;
          }
          .main-screen-card-title {
            margin: 0 0 3px 0;
            font-size: 14px;
            font-weight: 800;
            color: #25313d;
            letter-spacing: 0.2px;
          }
          .main-screen-card-subtitle {
            margin: 0 0 8px 0;
            font-size: 12px;
            color: #586776;
            font-weight: 600;
          }
          .main-screen-card .selfscout-main-btn {
            margin-bottom: 0;
            padding: 11px 10px;
            border-radius: 8px;
            font-size: 12px;
            font-weight: 800;
            letter-spacing: 0.2px;
          }
          .main-screen-card-create .selfscout-main-btn {
            background: linear-gradient(116deg, #1f6a58 0%, #2d8d76 100%);
            border-color: #1f6a58;
            color: #ffffff;
          }
          .main-screen-card-review .selfscout-main-btn {
            background: linear-gradient(116deg, #636d78 0%, #828c97 100%);
            border-color: #636d78;
            color: #ffffff;
          }
          .main-screen-card-data .selfscout-main-btn {
            background: linear-gradient(116deg, #3e5b4b 0%, #567661 100%);
            border-color: #3e5b4b;
            color: #ffffff;
          }
          .main-screen-card-system .selfscout-main-btn {
            background: linear-gradient(116deg, #727c87 0%, #99a3ae 100%);
            border-color: #727c87;
            color: #ffffff;
          }
          .main-screen-card .selfscout-main-btn:hover,
          .main-screen-card .selfscout-main-btn:focus {
            filter: brightness(1.03);
            transform: translateY(-1px);
          }
          @media (max-width: 991px) {
            .main-screen-grid {
              grid-template-columns: 1fr;
            }
            .main-screen-hero-title {
              font-size: 22px;
            }
          }
          .selfscout-wrap { font-family: 'Trebuchet MS', Tahoma, Verdana, sans-serif; }
          .selfscout-wrap .well {
            background: rgba(249, 252, 255, 0.97);
            border: 1px solid #c9d4df;
            color: #1e2d3b;
          }
          .selfscout-wrap .well h1,
          .selfscout-wrap .well h2,
          .selfscout-wrap .well h3,
          .selfscout-wrap .well h4,
          .selfscout-wrap .well h5,
          .selfscout-wrap .well h6,
          .selfscout-wrap .well p,
          .selfscout-wrap .well label,
          .selfscout-wrap .well .control-label {
            color: #1e2d3b;
          }
          .selfscout-wrap .well .text-muted,
          .selfscout-wrap .well .help-block {
            color: #5b6b7b !important;
          }
          .selfscout-wrap .well .form-control,
          .selfscout-wrap .well .selectize-input,
          .selfscout-wrap .well .selectize-dropdown,
          .selfscout-wrap .well .selectize-dropdown-content {
            color: #1f2f40;
            background-color: #ffffff;
          }
          .selfscout-wrap .well .checkbox label,
          .selfscout-wrap .well .radio label {
            color: #223447;
          }
          .selfscout-wrap .well table.dataTable thead th,
          .selfscout-wrap .well table.dataTable tbody td,
          .selfscout-wrap .well .dataTables_wrapper .dataTables_info,
          .selfscout-wrap .well .dataTables_wrapper .dataTables_filter label,
          .selfscout-wrap .well .dataTables_wrapper .dataTables_length label {
            color: #1f2f40;
          }
          .selfscout-wrap .well .dataTables_wrapper .dataTables_filter input,
          .selfscout-wrap .well .dataTables_wrapper .dataTables_length select {
            color: #1f2f40;
            background: #ffffff;
          }
          .lookup-flow-card {
            border: 1px solid #c0d1e2;
            border-radius: 9px;
            background: linear-gradient(130deg, #f8fbff 0%, #eef5fc 100%);
            padding: 11px 12px 8px 12px;
            margin-bottom: 12px;
            box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.8);
            color: #1f2f40;
          }
          .lookup-flow-title {
            margin: 0 0 3px 0;
            color: #1f4364;
            font-size: 13px;
            font-weight: 800;
            letter-spacing: 0.3px;
            text-transform: uppercase;
          }
          .lookup-flow-sub {
            margin: 0 0 8px 0;
            color: #3a5772;
            font-size: 12px;
            font-weight: 600;
          }
          .lookup-flow-card .form-group {
            margin-bottom: 8px;
          }
          .lookup-flow-hint {
            margin-top: 2px;
            min-height: 30px;
            border: 1px solid #d1deea;
            border-radius: 6px;
            background: rgba(255, 255, 255, 0.88);
            color: #284b6b;
            font-size: 12px;
            font-weight: 700;
            line-height: 1.35;
            padding: 6px 8px;
          }
          @media (max-width: 991px) {
            .lookup-flow-card .form-group {
              margin-bottom: 10px;
            }
          }
          .reports-shell {
            position: relative;
            display: flex;
            gap: 14px;
            align-items: flex-start;
            min-height: 420px;
          }
          .reports-shell::before {
            content: '';
            position: absolute;
            inset: 0;
            z-index: 0;
            pointer-events: none;
            border-radius: 8px;
            background:
              linear-gradient(120deg, rgba(255, 255, 255, 0.66) 0%, rgba(255, 255, 255, 0.20) 48%, rgba(210, 224, 238, 0.18) 100%),
              radial-gradient(circle at 1px 1px, rgba(36, 56, 78, 0.10) 1.15px, transparent 1.3px);
            background-size: auto, 18px 16px;
            opacity: 0.38;
          }
          .reports-filter-rail {
            position: sticky;
            top: 78px;
            z-index: 2;
            width: 250px;
            min-width: 250px;
            border: 1px solid #c7d5e2;
            border-radius: 8px;
            background: rgba(252, 254, 255, 0.98);
            box-shadow: 0 8px 20px rgba(25, 44, 64, 0.08);
            padding: 12px 12px 10px 12px;
          }
          .reports-filter-title {
            margin: 0 0 8px 0;
            color: #17324d;
            font-size: 14px;
            font-weight: 800;
            letter-spacing: 0.2px;
            text-transform: uppercase;
          }
          .reports-filter-rail .form-group {
            margin-bottom: 9px;
          }
          .reports-filter-rail .control-label {
            font-size: 11px;
            color: #314b66;
            font-weight: 700;
            letter-spacing: 0.2px;
            text-transform: uppercase;
          }
          .reports-filter-rail .form-control {
            border-color: #c4d2df;
          }
          .reports-filter-rail .btn {
            width: 100%;
            font-weight: 700;
          }
          .reports-main {
            position: relative;
            z-index: 1;
            flex: 1 1 auto;
            min-width: 0;
          }
          .reports-header-sticky {
            position: sticky;
            top: 78px;
            z-index: 3;
            border: 1px solid #c7d4e1;
            border-radius: 8px;
            background: rgba(247, 251, 255, 0.97);
            box-shadow: 0 7px 16px rgba(34, 53, 72, 0.07);
            margin-bottom: 10px;
            padding: 10px 12px 6px 12px;
          }
          .reports-filter-rail,
          .reports-main,
          .reports-header-sticky,
          .reports-table-wrap {
            color: #1f2f40;
          }
          .reports-page-title {
            margin: 0 0 3px 0;
            color: #16314b;
            font-size: 24px;
            font-weight: 800;
            letter-spacing: 0.3px;
            line-height: 1.18;
          }
          .reports-page-subtitle {
            margin: 0 0 7px 0;
            color: #4e6780;
            font-size: 13px;
          }
          .reports-sort-chips .shiny-options-group {
            display: flex;
            flex-wrap: wrap;
            gap: 7px;
          }
          .reports-sort-chips .radio-inline {
            margin-left: 0 !important;
            padding: 0;
          }
          .reports-sort-chips .radio-inline input[type='radio'] {
            display: none;
          }
          .reports-sort-chips .radio-inline span {
            display: inline-block;
            border: 1px solid #bfd0e0;
            background: #ffffff;
            color: #2f4a66;
            border-radius: 999px;
            font-size: 12px;
            line-height: 1.2;
            padding: 5px 11px;
            font-weight: 700;
            cursor: pointer;
            transition: all 0.14s ease;
          }
          .reports-sort-chips .radio-inline input[type='radio']:checked + span {
            background: #1f568a;
            border-color: #1f568a;
            color: #ffffff;
            box-shadow: 0 3px 8px rgba(31, 86, 138, 0.24);
          }
          .reports-bulk-actions {
            display: flex;
            flex-wrap: wrap;
            gap: 8px;
            align-items: center;
            margin-top: 9px;
          }
          .reports-bulk-actions .btn {
            font-weight: 700;
          }
          .reports-bulk-count {
            font-size: 12px;
            font-weight: 700;
            color: #4e6780;
          }
          .reports-table-wrap {
            border: 1px solid #c8d4e0;
            border-radius: 8px;
            background: rgba(255, 255, 255, 0.97);
            box-shadow: 0 10px 24px rgba(29, 43, 59, 0.07);
            padding: 10px;
          }
          .reports-table-wrap input.selfscout-row-check {
            cursor: pointer;
            transform: scale(1.12);
            margin: 0;
          }
          .reports-table-wrap td.selfscout-check-cell {
            min-width: 64px;
            padding: 8px 14px !important;
            text-align: center;
            cursor: pointer;
          }
          .reports-table-wrap .dataTables_wrapper .dataTables_filter label,
          .reports-table-wrap .dataTables_wrapper .dataTables_length label,
          .reports-table-wrap .dataTables_wrapper .dataTables_info {
            font-size: 12px;
            color: #39516b;
            font-weight: 600;
          }
          .reports-table-wrap table.dataTable thead th,
          .reports-table-wrap table.dataTable tbody td,
          .reports-table-wrap table.dataTable tbody tr,
          .reports-table-wrap .dataTables_wrapper .dataTables_empty {
            color: #1f2f40 !important;
            background-color: #ffffff !important;
          }
          .profile-shell {
            border: 1px solid #c8d4df;
            border-radius: 10px;
            background:
              linear-gradient(135deg, rgba(255, 255, 255, 0.96), rgba(244, 250, 255, 0.96)),
              radial-gradient(circle at 1px 1px, rgba(40, 62, 84, 0.08) 1px, transparent 1.2px);
            background-size: auto, 16px 14px;
            padding: 14px;
            box-shadow: 0 12px 26px rgba(27, 42, 58, 0.08);
            color: #1f2f40;
          }
          .profile-shell .nav-tabs > li > a {
            color: #23405b;
            font-weight: 700;
          }
          .profile-shell .nav-tabs > li.active > a,
          .profile-shell .nav-tabs > li.active > a:focus,
          .profile-shell .nav-tabs > li.active > a:hover {
            color: #173a5a;
            background: #f2f8ff;
            border-color: #bdd1e4 #bdd1e4 transparent;
          }
          .profile-hero {
            border: 1px solid #c4d3df;
            border-radius: 10px;
            background: #1d5f8f;
            color: #ecf5ff;
            padding: 14px 16px;
            margin-bottom: 12px;
            box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.12);
          }
          .profile-hero-top {
            display: flex;
            justify-content: space-between;
            align-items: flex-start;
            gap: 12px;
            flex-wrap: wrap;
          }
          .profile-player-name {
            margin: 0;
            font-size: 28px;
            line-height: 1.08;
            font-weight: 800;
            letter-spacing: 0.2px;
            color: #ecf5ff !important;
            text-shadow: none;
          }
          .profile-player-sub {
            margin: 5px 0 0 0;
            font-size: 13px;
            color: #d2e5f8 !important;
            font-weight: 600;
          }
          .profile-type-badge {
            border-radius: 999px;
            border: 1px solid rgba(255, 255, 255, 0.48);
            background: rgba(255, 255, 255, 0.14);
            color: #ffffff;
            font-size: 11px;
            font-weight: 800;
            text-transform: uppercase;
            letter-spacing: 0.5px;
            padding: 4px 10px;
          }
          .profile-top-grid {
            display: grid;
            grid-template-columns: 1fr 1fr;
            gap: 10px;
            margin-bottom: 11px;
          }
          .profile-card {
            border: 1px solid #c9d6e2;
            border-radius: 8px;
            background: rgba(255, 255, 255, 0.97);
            padding: 11px 12px;
            color: #1f2f40;
          }
          .profile-card-title {
            margin: 0 0 8px 0;
            font-size: 13px;
            font-weight: 800;
            color: #1e3a55;
            text-transform: uppercase;
            letter-spacing: 0.4px;
          }
          .profile-info-grid {
            display: grid;
            grid-template-columns: 1fr 1fr;
            gap: 6px 10px;
          }
          .profile-info-item {
            border: 1px solid #d7e1ea;
            border-radius: 6px;
            padding: 6px 7px;
            background: #f7fbff;
            color: #1f2f40;
          }
          .profile-info-label {
            font-size: 10px;
            font-weight: 800;
            color: #58708a;
            text-transform: uppercase;
            letter-spacing: 0.3px;
            margin-bottom: 2px;
          }
          .profile-info-value {
            font-size: 13px;
            color: #1d344a;
            font-weight: 700;
            line-height: 1.25;
          }
          .profile-section-title {
            margin: 0 0 7px 0;
            font-size: 16px;
            font-weight: 800;
            color: #16344f;
            letter-spacing: 0.2px;
          }
          .profile-card.compact-card {
            padding: 8px 10px;
          }
          .profile-card.compact-card .profile-section-title {
            margin: 0 0 5px 0;
            font-size: 14px;
          }
          .profile-card.compact-card .profile-info-grid {
            gap: 4px 6px;
          }
          .profile-card.compact-card .profile-info-item {
            padding: 4px 6px;
          }
          .profile-card.compact-card .profile-info-label {
            font-size: 9px;
            margin-bottom: 1px;
          }
          .profile-card.compact-card .profile-info-value {
            font-size: 12px;
            line-height: 1.15;
          }
          .profile-info-grid.pybaseball-basic-grid {
            grid-template-columns: repeat(4, minmax(0, 1fr));
          }
          .profile-info-grid.count-leverage-detail-grid {
            grid-template-columns: repeat(3, minmax(0, 1fr));
          }
          .profile-grade-grid {
            display: grid;
            grid-template-columns: repeat(3, minmax(0, 1fr));
            gap: 9px;
            margin-bottom: 11px;
          }
          .profile-grade-card {
            border: 1px solid #cad7e3;
            border-radius: 7px;
            background: #ffffff;
            padding: 8px 9px;
            color: #1f2f40;
          }
          .profile-grade-head {
            display: flex;
            align-items: center;
            justify-content: space-between;
            gap: 8px;
            margin-bottom: 6px;
          }
          .profile-grade-label {
            font-size: 12px;
            font-weight: 800;
            color: #1e3b55;
            line-height: 1.2;
          }
          .profile-grade-comment {
            border-top: 1px solid #e2e9f0;
            padding-top: 6px;
            margin-top: 2px;
            font-size: 12px;
            color: #40596f;
            line-height: 1.35;
            white-space: pre-wrap;
          }
          .profile-grade-comment em {
            font-style: normal;
            font-weight: 700;
            color: #2d4963;
          }
          .profile-notes {
            white-space: pre-wrap;
            font-size: 13px;
            color: #253f57;
            line-height: 1.45;
          }
          .profile-actions-bar {
            display: flex;
            flex-wrap: wrap;
            gap: 8px;
            align-items: center;
            margin-bottom: 12px;
          }
          .profile-actions-bar .btn {
            font-weight: 700;
          }
          .profile-footnote {
            margin-top: 10px;
            font-size: 12px;
            color: #4f677d;
            font-weight: 600;
          }
          .profile-eval-wrap {
            margin-top: 10px;
            padding-top: 8px;
            border-top: 1px solid #d8e2ec;
          }
          .grade-pill {
            display: inline-flex;
            align-items: center;
            justify-content: center;
            min-width: 52px;
            padding: 3px 10px;
            border-radius: 999px;
            font-size: 12px;
            font-weight: 800;
            line-height: 1.1;
            letter-spacing: 0.2px;
            border: 1px solid transparent;
            color: #ffffff;
          }
          .grade-pill-na {
            background: #a7b3bf;
            border-color: #95a3b1;
            color: #1b2c3d;
          }
          .grade-pill-low {
            background: #8f9aa6;
            border-color: #788694;
          }
          .grade-pill-mid {
            background: #3f6e9c;
            border-color: #315d87;
          }
          .grade-pill-high {
            background: #2f8f7a;
            border-color: #25705f;
          }
          .grade-pill-elite {
            background: #c47d1e;
            border-color: #a66712;
          }
          @media (max-width: 1200px) {
            .profile-info-grid.pybaseball-basic-grid {
              grid-template-columns: repeat(3, minmax(0, 1fr));
            }
            .profile-info-grid.count-leverage-detail-grid {
              grid-template-columns: repeat(2, minmax(0, 1fr));
            }
          }
          @media (max-width: 992px) {
            .reports-shell {
              flex-direction: column;
            }
            .reports-filter-rail,
            .reports-header-sticky {
              position: static;
              width: 100%;
              min-width: 0;
            }
            .profile-top-grid,
            .profile-info-grid,
            .profile-grade-grid {
              grid-template-columns: 1fr;
            }
            .profile-info-grid.pybaseball-basic-grid,
            .profile-info-grid.count-leverage-detail-grid {
              grid-template-columns: repeat(2, minmax(0, 1fr));
            }
          }
          @media (max-width: 640px) {
            .profile-info-grid.pybaseball-basic-grid,
            .profile-info-grid.count-leverage-detail-grid {
              grid-template-columns: 1fr;
            }
          }
          #selfscout-global-loader {
            position: fixed;
            inset: 0;
            z-index: 20000;
            background: rgba(19, 24, 29, 0.48);
            display: flex;
            align-items: center;
            justify-content: center;
            opacity: 0;
            visibility: hidden;
            transition: opacity 0.16s ease;
            pointer-events: none;
          }
          body.selfscout-loading #selfscout-global-loader {
            opacity: 1;
            visibility: visible;
            pointer-events: auto;
          }
          .selfscout-loader-card {
            background: #ffffff;
            border: 1px solid #d4dbe3;
            border-radius: 8px;
            box-shadow: 0 8px 20px rgba(0, 0, 0, 0.16);
            min-width: 170px;
            padding: 14px 18px;
            text-align: center;
            color: #1f2f40;
          }
          .selfscout-loader-spinner {
            width: 36px;
            height: 36px;
            margin: 0 auto 8px auto;
            border: 3px solid #dce4ec;
            border-top-color: #1f5a96;
            border-radius: 50%;
            animation: selfscout-spin 0.85s linear infinite;
          }
          .selfscout-loader-text {
            font-size: 13px;
            font-weight: 700;
            color: #304153;
            letter-spacing: 0.2px;
          }
          @keyframes selfscout-spin {
            from { transform: rotate(0deg); }
            to { transform: rotate(360deg); }
          }
          .selfscout-model-loading > .shiny-plot-output,
          .selfscout-model-loading > .html-widget,
          .selfscout-model-loading > .html-widget-output,
          .selfscout-model-loading > .shiny-html-output {
            position: relative;
          }
          .selfscout-model-loading > .recalculating {
            opacity: 0.40;
            transition: opacity 0.14s ease;
          }
          .selfscout-model-loading > .recalculating::after {
            content: \"\";
            position: absolute;
            top: 50%;
            left: 50%;
            width: 38px;
            height: 38px;
            margin-left: -19px;
            margin-top: -19px;
            border: 4px solid #dce4ec;
            border-top-color: #1f5a96;
            border-radius: 50%;
            animation: selfscout-spin 0.85s linear infinite;
            z-index: 30;
            pointer-events: none;
          }

          .board-layout { display: flex; gap: 14px; align-items: flex-start; }
          .board-sidebar {
            width: 250px;
            min-width: 250px;
            background: #343a40;
            color: #f0f3f6;
            border: 1px solid #25292d;
            border-radius: 4px;
            padding: 10px;
          }
          .board-sidebar-title {
            margin: 0 0 10px 0;
            font-size: 16px;
            font-weight: 700;
            text-transform: uppercase;
            letter-spacing: 0.4px;
          }
          .board-controls .form-group {
            margin-bottom: 8px;
          }
          .board-controls .control-label {
            color: #f0f3f6;
            font-size: 12px;
            margin-bottom: 4px;
          }
          .board-controls .form-control {
            font-size: 12px;
            height: 32px;
          }
          .board-controls .btn {
            width: 100%;
            margin-bottom: 6px;
          }
          .board-controls .btn:last-child {
            margin-bottom: 0;
          }
          .board-filters .form-group {
            margin-bottom: 7px;
          }
          .board-filters .control-label {
            color: #f0f3f6;
            font-size: 11px;
            margin-bottom: 3px;
          }
          .board-filters .form-control {
            font-size: 12px;
            height: 30px;
          }
          .board-tier-row {
            display: flex;
            align-items: center;
            justify-content: space-between;
            gap: 8px;
            background: #444b52;
            border-left: 3px solid #ff6a00;
            border-radius: 2px;
            padding: 6px 8px;
            margin-bottom: 6px;
          }
          .board-tier-name {
            font-size: 12px;
            font-weight: 700;
            color: #ffffff;
            overflow: hidden;
            white-space: nowrap;
            text-overflow: ellipsis;
            max-width: 130px;
            cursor: move;
          }
          .board-tier-actions .btn {
            padding: 1px 6px;
            line-height: 1.4;
            font-size: 11px;
            margin-left: 4px;
          }
          .board-main {
            flex: 1;
            background: #f1f3f5;
            border: 1px solid #c9ced4;
            border-radius: 4px;
            padding: 10px;
            overflow-x: auto;
            color: #1f2f40;
          }
          .board-main-top {
            display: flex;
            justify-content: space-between;
            align-items: center;
            margin-bottom: 8px;
          }
          .board-title {
            margin: 0;
            color: #2e3236;
            font-weight: 700;
          }
          .board-autosave-status {
            font-size: 12px;
            font-weight: 700;
            color: #2b6e3f;
            background: #e7f4ea;
            border: 1px solid #b9dcbc;
            border-radius: 12px;
            padding: 5px 10px;
            white-space: nowrap;
          }
          #bucket-list-selfscout_board_group .rank-list-container {
            background: #e9edf2;
            border: 1px solid #2f363d;
            border-top: 4px solid #2f363d;
            min-width: 240px;
          }
          #bucket-list-selfscout_board_group .rank-list-title {
            margin: 0;
            padding: 8px 10px;
            color: #8a3d00;
            font-size: 28px;
            font-weight: 700;
            text-transform: uppercase;
            border-bottom: 1px solid #d4d9de;
            background: #ffffff;
            cursor: move;
          }
          #bucket-list-selfscout_board_group .rank-list {
            min-height: 520px;
            background: #f8fafc;
            padding: 8px;
            color: #1f2f40;
          }
          #bucket-list-selfscout_board_group .rank-list-item {
            border-radius: 4px;
            border-left: 4px solid #0c7a42;
            background: #0c7a42;
            color: #ffffff;
            padding: 8px;
            margin-bottom: 7px;
            font-size: 12px;
            font-weight: 700;
            line-height: 1.3;
            cursor: pointer;
          }
          #bucket-list-selfscout_board_group .rank-list-item.board-pill-open,
          #rank-list-board_unranked .rank-list-item.board-pill-open {
            box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.45);
          }
          .board-pill-expand {
            margin-top: 8px;
            padding-top: 6px;
            border-top: 1px solid rgba(255, 255, 255, 0.5);
            font-size: 11px;
            font-weight: 500;
            line-height: 1.35;
          }
          .board-pill-detail {
            margin-bottom: 3px;
          }
          .board-pill-profile-btn {
            margin-top: 6px;
            color: #f4f8fb;
          }
          .pdf-export-layout {
            display: flex;
            gap: 12px;
            align-items: flex-start;
          }
          .pdf-export-sidebar {
            width: 260px;
            min-width: 260px;
            background: #343a40;
            color: #f0f3f6;
            border: 1px solid #25292d;
            border-radius: 4px;
            padding: 10px;
          }
          .pdf-export-main {
            flex: 1;
            background: #f1f3f5;
            border: 1px solid #c9ced4;
            border-radius: 4px;
            padding: 10px;
            color: #1f2f40;
          }
          .pdf-export-title {
            margin-top: 0;
            margin-bottom: 6px;
            color: #2e3236;
            font-weight: 700;
          }
          .pdf-export-checklist {
            max-height: 520px;
            overflow-y: auto;
            border: 1px solid #d4d9de;
            background: #ffffff;
            border-radius: 4px;
            padding: 8px;
            color: #1f2f40;
          }
          .pdf-export-checklist .checkbox {
            margin-top: 4px;
            margin-bottom: 4px;
          }
          #rank-list-board_unranked .rank-list-item {
            background: #5f6873;
            border-left-color: #46515d;
            color: #ffffff;
          }
          .board-unranked-compact .rank-list-container {
            border: 1px solid #25292d;
            border-top: 3px solid #ff6a00;
            background: #2f353b;
          }
          .board-unranked-compact .rank-list-title {
            color: #ffb26b;
            font-size: 14px;
            font-weight: 700;
            margin: 0;
            padding: 6px 8px;
            border-bottom: 1px solid #46505a;
            background: #3a4148;
          }
          .board-unranked-compact .rank-list {
            min-height: 120px;
            max-height: 180px;
            overflow-y: auto;
            padding: 6px;
            background: #404850;
          }
          .board-unranked-compact .rank-list-item {
            background: #5f6873;
            border-left: 3px solid #46515d;
            color: #fff;
            font-size: 11px;
            padding: 6px;
            margin-bottom: 5px;
          }
          .board-unranked-search .form-group {
            margin-bottom: 6px;
          }
          .board-unranked-search .control-label {
            color: #cfd7df;
            font-size: 11px;
            margin-bottom: 3px;
          }
          .board-unranked-search .form-control {
            height: 30px;
            font-size: 12px;
            background: #4a525a;
            color: #fff;
            border: 1px solid #616b74;
          }
          .board-unranked-search .form-control::placeholder {
            color: #c6ccd3;
          }
          .video-library-item {
            border: 1px solid #d7dde3;
            border-radius: 4px;
            background: #f8fafc;
            padding: 10px;
            margin-bottom: 10px;
            color: #1f2f40;
          }
          .video-library-item .form-group {
            margin-bottom: 6px;
          }
          .video-library-actions .btn {
            margin-right: 6px;
          }
          .video-library-video {
            width: 100%;
            max-width: 520px;
            max-height: 300px;
            height: auto;
            border: 1px solid #d0d6dc;
            border-radius: 4px;
            background: #000;
            object-fit: contain;
          }
          .eval-pipeline-row {
            display: flex;
            gap: 10px;
            overflow-x: auto;
            padding: 4px 0 8px 0;
          }
          .eval-card {
            flex: 0 0 280px;
            max-width: 320px;
            border: 1px solid #d5dce4;
            border-top: 4px solid #1f5a96;
            border-radius: 4px;
            background: #ffffff;
            padding: 10px;
            box-shadow: 0 1px 2px rgba(0, 0, 0, 0.06);
            color: #1f2f40;
          }
          .eval-card-top {
            display: flex;
            justify-content: space-between;
            align-items: center;
            gap: 8px;
            margin-bottom: 4px;
          }
          .eval-grade-badge {
            display: inline-block;
            color: #fff;
            font-weight: 700;
            font-size: 12px;
            border-radius: 10px;
            padding: 2px 8px;
            letter-spacing: 0.2px;
          }
          .eval-evaluator {
            font-size: 12px;
            font-weight: 700;
            color: #2f3b45;
            text-align: right;
          }
          .eval-time {
            font-size: 11px;
            color: #6a7580;
            margin-bottom: 6px;
          }
          .eval-summary {
            font-size: 12px;
            margin-bottom: 6px;
            color: #1f2f40;
          }
          .eval-recommendation {
            font-size: 12px;
            margin-bottom: 0;
            color: #1f2f40;
          }
          .eval-empty {
            border: 1px dashed #b7c1cb;
            border-radius: 4px;
            padding: 10px;
            color: #5f6c78;
            background: #f8fafc;
            min-width: 240px;
          }
          .eval-add-form {
            margin-top: 6px;
            border: 1px solid #d4dbe3;
            background: #f7fafc;
            border-radius: 4px;
            padding: 10px;
            color: #1f2f40;
          }
          .settings-section {
            border: 1px solid #d4dbe3;
            border-radius: 4px;
            background: #f9fbfd;
            padding: 12px;
            margin-bottom: 12px;
            color: #1f2f40;
          }
          .settings-section h4 {
            margin-top: 0;
            margin-bottom: 10px;
            color: #1e2d3b;
          }
          .settings-note {
            font-size: 12px;
            color: #5f6b76;
            margin-bottom: 8px;
          }
          .team-member-row {
            display: flex;
            align-items: center;
            gap: 8px;
            border-bottom: 1px solid #e4eaf0;
            padding: 6px 0;
            flex-wrap: wrap;
          }
          .team-member-row:last-child {
            border-bottom: 0;
          }
          .team-member-name {
            min-width: 180px;
            font-weight: 700;
            color: #2f3b45;
          }
          .team-member-role {
            min-width: 140px;
          }
          .activity-table-wrap {
            max-height: 300px;
            overflow: auto;
            border: 1px solid #d8dee5;
            border-radius: 4px;
            background: #fff;
            padding: 8px;
            color: #1f2f40;
          }
          .roster-builder-main {
            color: #1f2f40;
          }
          .modal-content,
          .modal-header,
          .modal-body,
          .modal-footer,
          .popover,
          .dropdown-menu,
          .selectize-dropdown,
          .datepicker,
          .datepicker-dropdown,
          .daterangepicker,
          .shiny-notification,
          .leaflet-popup-content-wrapper,
          .leaflet-popup-tip {
            background-color: #ffffff;
            color: #1f2f40;
          }
          .modal-content .close {
            color: #1f2f40;
            opacity: 0.85;
          }
          .modal-content .close:hover,
          .modal-content .close:focus {
            color: #0f1e2f;
            opacity: 1;
          }
          .modal-content h1,
          .modal-content h2,
          .modal-content h3,
          .modal-content h4,
          .modal-content h5,
          .modal-content h6,
          .modal-content p,
          .modal-content label,
          .modal-content .control-label,
          .modal-content .help-block,
          .modal-content .form-control,
          .modal-content .checkbox label,
          .modal-content .radio label {
            color: #1f2f40;
          }
          .modal-content .text-muted,
          .popover .text-muted,
          .dropdown-menu .text-muted {
            color: #5b6b7b !important;
          }
          .dropdown-menu > li > a {
            color: #1f2f40;
          }
          .dropdown-menu > li > a:hover,
          .dropdown-menu > li > a:focus {
            color: #14314a;
            background: #eef4fb;
          }
          .selectize-dropdown .option {
            background: #ffffff;
            color: #1f2f40;
          }
          .selectize-dropdown .option.active {
            background: #eef4fb;
            color: #14314a;
          }
          .shiny-notification {
            border: 1px solid #c8d4e0;
            box-shadow: 0 6px 18px rgba(19, 35, 52, 0.16);
          }
          .leaflet-popup-content,
          .leaflet-popup-content p,
          .leaflet-popup-content a {
            color: #1f2f40;
          }
          .tooltip-inner {
            background-color: #1f2f40;
            color: #f7fbff;
          }
          body.selfscout-compact .well {
            margin-bottom: 10px;
            padding: 10px;
          }
          body.selfscout-compact .form-group {
            margin-bottom: 8px;
          }
          body.selfscout-compact .selfscout-main-btn {
            padding: 12px 10px;
            margin-bottom: 10px;
          }
          body.selfscout-compact .main-screen-card .selfscout-main-btn {
            padding: 9px 10px;
            margin-bottom: 0;
          }
          body.selfscout-compact .settings-section {
            padding: 10px;
            margin-bottom: 10px;
          }
          .roster-builder-layout {
            display: flex;
            gap: 12px;
            align-items: flex-start;
          }
          .roster-builder-sidebar {
            width: 260px;
            min-width: 260px;
            background: #343a40;
            color: #f0f3f6;
            border: 1px solid #25292d;
            border-radius: 4px;
            padding: 10px;
          }
          .roster-builder-main {
            flex: 1;
            background: #f1f3f5;
            border: 1px solid #c9ced4;
            border-radius: 4px;
            padding: 10px;
          }
          .roster-builder-header h3 {
            margin-top: 0;
            margin-bottom: 4px;
            color: #2e3236;
            font-weight: 700;
          }
          .roster-builder-header p {
            margin-bottom: 10px;
            color: #52606d;
            font-size: 12px;
          }
          .roster-limit-status {
            margin: 0 0 10px 0;
            font-size: 14px;
            font-weight: 800;
            color: #1e2f3f;
          }
          .roster-autosave-status {
            margin: 0 0 8px 0;
            font-size: 12px;
            font-weight: 700;
            color: #3a546f;
          }
          .roster-board-actions .btn {
            width: 48.5%;
            margin-bottom: 6px;
          }
          .roster-board-actions .btn + .btn {
            margin-left: 3%;
          }
          .roster-preload-help {
            font-size: 11px;
            color: #d7dfe7;
            margin-top: -3px;
            margin-bottom: 6px;
            line-height: 1.35;
          }
          .roster-pool {
            min-height: 420px;
            max-height: 520px;
            overflow-y: auto;
            border: 1px solid #5b646d;
            border-radius: 4px;
            background: #2b3137;
            padding: 6px;
          }
          .roster-pool .roster-pill {
            margin-bottom: 4px;
          }
          .roster-field-wrapper {
            position: relative;
            width: 100%;
            min-height: 620px;
            border: 1px solid #8fb354;
            border-radius: 6px;
            overflow: hidden;
            background-color: #7fb636;
            background-image: url('roster_field.svg');
            background-position: center center;
            background-repeat: no-repeat;
            background-size: cover;
          }
          .roster-field-dirt {
            display: none;
          }
          .roster-slot {
            position: absolute;
            width: 156px;
            min-height: 104px;
            border-radius: 10px;
            border: 2px solid rgba(255, 255, 255, 0.78);
            box-shadow: 0 3px 8px rgba(0, 0, 0, 0.16);
            display: flex;
            flex-direction: column;
            align-items: center;
            justify-content: flex-start;
            padding: 6px 6px 7px 6px;
            z-index: 3;
          }
          .roster-slot-title {
            color: #ffffff;
            font-size: 10px;
            font-weight: 800;
            letter-spacing: 0.3px;
            text-transform: uppercase;
            margin-bottom: 4px;
            text-shadow: 0 1px 1px rgba(0, 0, 0, 0.35);
          }
          .roster-slot-drop {
            width: 100%;
            min-height: 62px;
            max-height: 76px;
            overflow-y: auto;
            padding: 2px;
          }
          .roster-slot-of { background: #de7a1c; }
          .roster-slot-if { background: #c73137; }
          .roster-slot-c { background: #8f25b8; }
          .roster-slot-sp { background: #147f95; }
          .roster-slot-rp { background: #1b1f24; }
          .roster-pill {
            border-radius: 8px;
            padding: 2px 5px;
            margin: 1px 0;
            font-size: 10px;
            line-height: 1.2;
            font-weight: 800;
            color: #ffffff;
            background: rgba(24, 74, 121, 0.6);
            border-left: 3px solid rgba(255, 255, 255, 0.82);
            box-shadow: 0 1px 2px rgba(0, 0, 0, 0.25);
            cursor: move;
            white-space: nowrap;
            overflow: hidden;
            text-overflow: ellipsis;
          }
          .roster-pill small {
            font-size: 9px;
            opacity: 0.85;
            margin-left: 4px;
          }
          .roster-pill.group-if { background: rgba(200, 52, 59, 0.6); }
          .roster-pill.group-of { background: rgba(216, 120, 25, 0.6); }
          .roster-pill.group-c { background: rgba(141, 34, 183, 0.6); }
          .roster-pill.group-sp { background: rgba(18, 127, 149, 0.6); }
          .roster-pill.group-rp { background: rgba(34, 96, 192, 0.64); }
          .roster-pill.group-swing { background: rgba(77, 84, 96, 0.6); }
          .roster-pill.source-placeholder:not(.group-rp) {
            background: rgba(44, 149, 71, 0.66) !important;
            border-left-color: rgba(180, 246, 194, 0.95);
            color: #f1fff4;
          }
          .roster-pill.source-placeholder.group-rp {
            background: rgba(34, 96, 192, 0.72) !important;
            border-left-color: rgba(189, 219, 255, 0.95);
            color: #f3f9ff;
          }
          .roster-empty-msg {
            color: rgba(255, 255, 255, 0.82);
            font-size: 10px;
            font-weight: 700;
            text-align: center;
            padding-top: 17px;
          }
          .sortable-ghost {
            opacity: 0.45;
            border: 1px dashed rgba(255, 255, 255, 0.85);
            min-height: 18px;
            border-radius: 6px;
          }
          .roster-filter-note {
            font-size: 11px;
            color: #d7dfe7;
            margin: 6px 0 8px 0;
          }

          @media (max-width: 991px) {
            .selfscout-wrap {
              max-width: 100%;
              padding-left: 10px;
              padding-right: 10px;
            }
            .selfscout-topbar {
              flex-direction: column;
              align-items: stretch;
              gap: 8px;
            }
            .selfscout-topbar > div:last-child .btn {
              margin-top: 4px;
              margin-right: 4px;
            }
            .selfscout-top-actions {
              justify-content: flex-start;
            }
            .selfscout-workspace-status {
              text-align: left;
            }
            .selfscout-main-btn {
              padding: 14px 10px;
              font-size: 14px;
            }
            .board-layout {
              flex-direction: column;
            }
            .board-sidebar {
              width: 100%;
              min-width: 0;
            }
            .pdf-export-layout {
              flex-direction: column;
            }
            .roster-builder-layout {
              flex-direction: column;
            }
            .pdf-export-sidebar {
              width: 100%;
              min-width: 0;
            }
            .roster-builder-sidebar {
              width: 100%;
              min-width: 0;
            }
            .pdf-export-main {
              width: 100%;
            }
            .roster-builder-main {
              width: 100%;
            }
            .board-main {
              width: 100%;
              padding: 8px;
            }
            .roster-field-wrapper {
              min-height: 760px;
            }
            .board-main-top {
              flex-direction: column;
              align-items: flex-start;
              gap: 8px;
            }
            .board-autosave-status {
              width: 100%;
              text-align: left;
            }
            #bucket-list-selfscout_board_group .rank-list-container {
              min-width: 200px;
            }
            #bucket-list-selfscout_board_group .rank-list-title {
              font-size: 18px;
              padding: 7px 8px;
            }
            #bucket-list-selfscout_board_group .rank-list {
              min-height: 300px;
            }
            .board-controls .btn,
            .board-controls .btn-group,
            .board-controls .btn-group .btn {
              width: 100%;
            }
            .eval-card {
              flex-basis: 240px;
            }
          }

          @media (max-width: 575px) {
            .selfscout-auth {
              max-width: 100%;
              margin: 15px auto;
            }
            .selfscout-title {
              font-size: 24px;
            }
            .selfscout-subtitle {
              font-size: 13px;
            }
            .board-tier-name {
              max-width: 110px;
            }
            #bucket-list-selfscout_board_group .rank-list-container {
              min-width: 170px;
            }
            .board-unranked-compact .rank-list {
              max-height: 140px;
            }
          }
          "
        )
      ),
      tags$script(src = "https://cdn.jsdelivr.net/npm/html2canvas@1.4.1/dist/html2canvas.min.js"),
      tags$script(src = "https://cdn.jsdelivr.net/npm/sortablejs@1.15.2/Sortable.min.js"),
      tags$script(
        HTML(
          "
          (function() {
            var SESSION_TOKEN_KEY = 'selfscout_persistent_session_token_v1';
            var SELFSCOUT_ALLOWED_ROUTES = {
              login: 1,
              register: 1,
              recover: 1,
              main: 1,
              new_hitter: 1,
              new_pitcher: 1,
              view_hitter: 1,
              view_pitcher: 1,
              view_boards: 1,
              view_roster_builder: 1,
              pdf_exporter: 1,
              dev_tools: 1,
              view_map: 1,
              account_settings: 1,
              hitter_profile: 1,
              pitcher_profile: 1
            };

            function readSessionToken() {
              try {
                return String(window.localStorage.getItem(SESSION_TOKEN_KEY) || '');
              } catch (e) {
                return '';
              }
            }

            function writeSessionToken(token) {
              try {
                var clean = String(token || '').trim();
                if (clean) {
                  window.localStorage.setItem(SESSION_TOKEN_KEY, clean);
                } else {
                  window.localStorage.removeItem(SESSION_TOKEN_KEY);
                }
              } catch (e) {}
            }

            function scrollToTopNow() {
              try {
                window.scrollTo(0, 0);
                if (document && document.documentElement) document.documentElement.scrollTop = 0;
                if (document && document.body) document.body.scrollTop = 0;
              } catch (e) {}
            }

            function sendResumeToken() {
              if (typeof Shiny === 'undefined') return;
              var token = readSessionToken();
              if (!token) return;
              Shiny.setInputValue('resume_session_token', { token: token, nonce: Date.now() }, { priority: 'event' });
            }

            function normalizeRoute(route) {
              var clean = String(route || '').trim().toLowerCase();
              if (!clean) return '';
              return SELFSCOUT_ALLOWED_ROUTES[clean] ? clean : '';
            }

            function currentHashRoute() {
              var hash = String(window.location.hash || '').replace(/^#/, '').trim().toLowerCase();
              return normalizeRoute(hash);
            }

            function setHashRoute(route, replaceState) {
              var clean = normalizeRoute(route);
              if (!clean) return;
              var nextHash = '#' + clean;
              if (String(window.location.hash || '') === nextHash) return;
              if (replaceState && window.history && typeof window.history.replaceState === 'function') {
                window.history.replaceState(null, '', nextHash);
              } else {
                window.location.hash = clean;
              }
            }

            function emitRouteFromHash() {
              if (typeof Shiny === 'undefined') return;
              var route = currentHashRoute();
              if (!route) return;
              Shiny.setInputValue('browser_route_screen', { screen: route, nonce: Date.now() }, { priority: 'event' });
            }

            var loaderShowTimer = null;
            var loaderHideTimer = null;
            var loaderIsBusy = false;
            var loaderVisibleSince = 0;

            function setLoaderVisible(show) {
              if (show) {
                if (loaderHideTimer) {
                  clearTimeout(loaderHideTimer);
                  loaderHideTimer = null;
                }
                if (!document.body.classList.contains('selfscout-loading')) {
                  document.body.classList.add('selfscout-loading');
                  loaderVisibleSince = Date.now();
                }
                return;
              }

              var now = Date.now();
              var minVisibleMs = 380;
              var elapsed = now - loaderVisibleSince;
              var wait = Math.max(0, minVisibleMs - elapsed);
              setTimeout(function() {
                document.body.classList.remove('selfscout-loading');
              }, wait);
            }

            function scheduleLoaderShow() {
              loaderIsBusy = true;
              if (loaderHideTimer) {
                clearTimeout(loaderHideTimer);
                loaderHideTimer = null;
              }
              if (document.body.classList.contains('selfscout-loading')) return;
              if (loaderShowTimer) return;
              loaderShowTimer = setTimeout(function() {
                loaderShowTimer = null;
                if (loaderIsBusy) {
                  setLoaderVisible(true);
                }
              }, 650);
            }

            function clearLoaderShowAndHide() {
              loaderIsBusy = false;
              if (loaderShowTimer) {
                clearTimeout(loaderShowTimer);
                loaderShowTimer = null;
              }
              if (loaderHideTimer) return;
              loaderHideTimer = setTimeout(function() {
                loaderHideTimer = null;
                setLoaderVisible(false);
              }, 260);
            }

            function registerShinyHandlers() {
              if (typeof Shiny === 'undefined' || !Shiny.addCustomMessageHandler) {
                setTimeout(registerShinyHandlers, 40);
                return;
              }

              Shiny.addCustomMessageHandler('selfscout_set_compact_mode', function(msg) {
                var enabled = !!(msg && msg.enabled);
                document.body.classList.toggle('selfscout-compact', enabled);
              });

              Shiny.addCustomMessageHandler('selfscout_session_token', function(msg) {
                var token = (msg && msg.token) ? String(msg.token) : '';
                writeSessionToken(token);
                if (msg && msg.resend) {
                  setTimeout(sendResumeToken, 0);
                }
              });

              Shiny.addCustomMessageHandler('selfscout_scroll_top', function() {
                setTimeout(scrollToTopNow, 0);
              });

              Shiny.addCustomMessageHandler('selfscout_set_route', function(msg) {
                var route = msg && msg.screen ? msg.screen : '';
                var replaceState = !!(msg && msg.replace);
                setHashRoute(route, replaceState);
              });

              Shiny.addCustomMessageHandler('selfscout_plotly_resize', function(msg) {
                var outputId = (msg && msg.id) ? String(msg.id) : '';
                if (!outputId) return;
                var delay = (msg && Number.isFinite(Number(msg.delay_ms))) ? Number(msg.delay_ms) : 100;
                if (delay < 0) delay = 0;
                setTimeout(function() {
                  var root = document.getElementById(outputId);
                  if (!root || typeof Plotly === 'undefined' || !Plotly.Plots || !Plotly.Plots.resize) {
                    return;
                  }
                  var graphDiv = root.querySelector ? (root.querySelector('.js-plotly-plot') || root) : root;
                  try {
                    Plotly.Plots.resize(graphDiv);
                  } catch (e) {}
                }, delay);
              });

              Shiny.addCustomMessageHandler('selfscout_clear_bulk_checks', function(msg) {
                var tableId = (msg && msg.table_id) ? String(msg.table_id) : '';
                var inputId = (msg && msg.input_id) ? String(msg.input_id) : '';
                if (!tableId || !inputId) return;
                var host = document.getElementById(tableId);
                if (host) {
                  var checks = host.querySelectorAll('input.selfscout-row-check');
                  checks.forEach(function(cb) { cb.checked = false; });
                }
                window.__selfscoutBulkSelections = window.__selfscoutBulkSelections || {};
                window.__selfscoutBulkSelections[tableId] = {};
                Shiny.setInputValue(inputId, [], { priority: 'event' });
              });

            }

            registerShinyHandlers();
            try {
              if (window.history && 'scrollRestoration' in window.history) {
                window.history.scrollRestoration = 'manual';
              }
            } catch (e) {}
            window.addEventListener('popstate', function() {
              setTimeout(scrollToTopNow, 0);
            });
            window.addEventListener('hashchange', function() {
              setTimeout(scrollToTopNow, 0);
              emitRouteFromHash();
            });
            setLoaderVisible(true);
            document.addEventListener('shiny:connected', function() {
              loaderIsBusy = false;
              setTimeout(scrollToTopNow, 0);
              setTimeout(sendResumeToken, 40);
              setTimeout(emitRouteFromHash, 70);
              setTimeout(clearLoaderShowAndHide, 260);
            });
            document.addEventListener('shiny:disconnected', function() {
              loaderIsBusy = true;
              setLoaderVisible(true);
            });
            document.addEventListener('shiny:busy', scheduleLoaderShow);
            document.addEventListener('shiny:idle', clearLoaderShowAndHide);
          })();
          "
        )
      )
    ),
    div(
      id = "selfscout-global-loader",
      `aria-live` = "polite",
      `aria-busy` = "true",
      tags$div(
        class = "selfscout-loader-card",
        tags$div(class = "selfscout-loader-spinner"),
        tags$div(class = "selfscout-loader-text", "Loading...")
      )
    ),
    div(class = "selfscout-wrap", uiOutput("auth_gate"))
  )
}

login_panel_ui <- function(auth_screen = "login") {
  auth_screen <- tolower(trimws(as.character(auth_screen)))
  if (!(auth_screen %in% c("login", "register", "recover"))) {
    auth_screen <- "login"
  }

  auth_page_body <- switch(
    auth_screen,
    "register" = tagList(
      textInput("register_username", "Username"),
      passwordInput("register_password", "Password"),
      passwordInput("register_confirm_password", "Confirm Password"),
      actionButton("register_btn", "Create Account", class = "btn-primary")
    ),
    "recover" = tagList(
      textInput("recover_username", "Username"),
      textInput("recover_key", "Recovery Key"),
      passwordInput("recover_new_password", "New Password"),
      passwordInput("recover_confirm_password", "Confirm New Password"),
      actionButton("recover_password_btn", "Reset Password", class = "btn-warning")
    ),
    tagList(
      textInput("login_username", "Username"),
      passwordInput("login_password", "Password"),
      actionButton("login_btn", "Log In", class = "btn-primary")
    )
  )

  div(
    class = "selfscout-auth",
    h2("SelfScout Baseball", class = "selfscout-title"),
    p("Baseball scouting department workspace", class = "selfscout-subtitle"),
    div(
      class = "selfscout-auth-nav",
      actionButton("auth_go_login_btn", "Login", class = if (identical(auth_screen, "login")) "btn-primary btn-sm" else "btn-default btn-sm"),
      actionButton("auth_go_register_btn", "Create Account", class = if (identical(auth_screen, "register")) "btn-primary btn-sm" else "btn-default btn-sm"),
      actionButton("auth_go_recover_btn", "Lost Password", class = if (identical(auth_screen, "recover")) "btn-primary btn-sm" else "btn-default btn-sm")
    )
    ,
    div(class = "selfscout-auth-page", auth_page_body)
  )
}

dashboard_shell_ui <- function() {
  tagList(
    div(
      class = "selfscout-topbar",
      div(
        h2("SelfScout Baseball", class = "selfscout-title"),
        p("Baseball scouting department workspace", class = "selfscout-subtitle")
      ),
      div(
        class = "selfscout-top-actions",
        span(textOutput("logged_in_user", inline = TRUE), class = "selfscout-user"),
        div(
          class = "selfscout-workspace-select",
          selectInput("workspace_scope", "Workspace", choices = c("Personal Workspace" = "personal"), selected = "personal")
        ),
        actionButton("create_team_btn", "New Team", class = "btn-default btn-sm"),
        actionButton("join_team_btn", "Join Team", class = "btn-default btn-sm"),
        actionButton("recovery_key_btn", "Recovery Key", class = "btn-warning btn-sm"),
        actionButton("go_account_settings_btn", "Account Settings", class = "btn-default btn-sm"),
        uiOutput("creator_tools_top_btn"),
        uiOutput("devtools_top_btn"),
        actionButton("go_main_btn", "Main Screen", class = "btn-default btn-sm"),
        actionButton("logout_btn", "Log Out", class = "btn-danger btn-sm"),
        div(class = "selfscout-workspace-status", textOutput("active_workspace_text", inline = TRUE))
      )
    ),
    uiOutput("screen_ui")
  )
}

main_screen_ui <- function() {
  action_card <- function(title, subtitle, button_id, button_label, card_class = "main-screen-card-data") {
    div(
      class = paste("main-screen-card", card_class),
      tags$p(title, class = "main-screen-card-title"),
      tags$p(subtitle, class = "main-screen-card-subtitle"),
      actionButton(
        button_id,
        button_label,
        class = "btn btn-sm selfscout-main-btn"
      )
    )
  }

  tagList(
    div(class = "selfscout-workspace-banner", textOutput("main_workspace_banner", inline = TRUE)),
    wellPanel(
      div(
        class = "main-screen-shell",
        div(
          class = "main-screen-hero",
          tags$h3("Main Screen", class = "main-screen-hero-title"),
          tags$p("Choose your next scouting action. Fast paths are grouped into create, review, data, and system tools.", class = "main-screen-hero-subtitle")
        ),
        div(
          class = "main-screen-grid",
          action_card(
            title = "Create Hitter Report",
            subtitle = "Start a new hitter evaluation with the full scouting template.",
            button_id = "go_new_hitter_btn",
            button_label = "NEW HITTER REPORT",
            card_class = "main-screen-card-create"
          ),
          action_card(
            title = "Create Pitcher Report",
            subtitle = "Start a new pitcher evaluation with role and pitch-grade inputs.",
            button_id = "go_new_pitcher_btn",
            button_label = "NEW PITCHER REPORT",
            card_class = "main-screen-card-create"
          ),
          action_card(
            title = "Hitter Reports",
            subtitle = "Review, filter, and edit existing hitter reports.",
            button_id = "go_view_hitter_btn",
            button_label = "VIEW/EDIT HITTER REPORTS",
            card_class = "main-screen-card-review"
          ),
          action_card(
            title = "Pitcher Reports",
            subtitle = "Review, filter, and edit existing pitcher reports.",
            button_id = "go_view_pitcher_btn",
            button_label = "VIEW/EDIT PITCHER REPORTS",
            card_class = "main-screen-card-review"
          ),
          action_card(
            title = "Boards",
            subtitle = "Rank players across categories and track board movement.",
            button_id = "go_view_boards_btn",
            button_label = "VIEW BOARDS",
            card_class = "main-screen-card-data"
          ),
          action_card(
            title = "Map",
            subtitle = "Explore player locations and run geocoding workflows.",
            button_id = "go_view_map_btn",
            button_label = "VIEW MAP",
            card_class = "main-screen-card-data"
          ),
          action_card(
            title = "Roster Builder",
            subtitle = "Build flexible depth charts with roster constraints.",
            button_id = "go_view_roster_builder_btn",
            button_label = "ROSTER BUILDER",
            card_class = "main-screen-card-system"
          ),
          action_card(
            title = "PDF Exporter",
            subtitle = "Generate polished scouting packets from selected reports.",
            button_id = "go_pdf_exporter_btn",
            button_label = "PDF EXPORTER",
            card_class = "main-screen-card-system"
          )
        )
      )
    )
  )
}

account_settings_ui <- function() {
  wellPanel(
    h3("Account Settings"),
    div(
      class = "settings-section",
      h4("1. Profile"),
      fluidRow(
        column(width = 6, textInput("settings_display_name", "Display Name")),
        column(width = 6, textInput("settings_role_title", "Role/Title"))
      ),
      fluidRow(
        column(width = 6, textInput("settings_primary_org", "Primary Organization")),
        column(width = 6, textInput("settings_profile_photo_url", "Profile Photo URL"))
      ),
      fluidRow(
        column(
          width = 8,
          fileInput(
            "settings_profile_photo_file",
            "Upload Profile Photo",
            accept = c("image/png", "image/jpeg", "image/jpg", "image/gif", "image/webp")
          )
        ),
        column(
          width = 4,
          br(),
          actionButton("upload_profile_photo_btn", "Upload Photo", class = "btn-default btn-sm")
        )
      ),
      uiOutput("settings_profile_photo_preview"),
      actionButton("save_profile_settings_btn", "Save Profile", class = "btn-primary btn-sm")
    ),
    div(
      class = "settings-section",
      h4("2. Security"),
      passwordInput("settings_current_password", "Current Password"),
      fluidRow(
        column(width = 6, passwordInput("settings_new_password", "New Password")),
        column(width = 6, passwordInput("settings_confirm_password", "Confirm New Password"))
      ),
      actionButton("change_password_btn", "Change Password", class = "btn-warning btn-sm"),
      tags$span(style = "margin-left:8px;"),
      actionButton("regen_recovery_key_settings_btn", "Regenerate Recovery Key", class = "btn-default btn-sm")
    ),
    div(
      class = "settings-section",
      h4("3. Preferences"),
      fluidRow(
        column(
          width = 4,
          selectInput(
            "settings_landing_screen",
            "Default Landing Screen",
            choices = c("Main Screen" = "main", "Boards" = "view_boards", "Roster Builder" = "view_roster_builder", "Hitter Reports" = "view_hitter", "Pitcher Reports" = "view_pitcher", "Map" = "view_map", "PDF Exporter" = "pdf_exporter"),
            selected = "main"
          )
        ),
        column(width = 4, selectInput("settings_default_board", "Default Board", choices = c("Auto" = ""))),
        column(width = 4, textInput("settings_timezone", "Time Zone"))
      ),
      fluidRow(
        column(width = 4, textInput("settings_date_format", "Date Format")),
        column(width = 4, checkboxInput("settings_compact_mode", "Compact Mode", value = FALSE))
      ),
      actionButton("save_preferences_btn", "Save Preferences", class = "btn-primary btn-sm")
    ),
    div(
      class = "settings-section",
      h4("4. Personal Workspace Report Defaults"),
      p(class = "settings-note", "These defaults apply when Workspace is set to Personal."),
      fluidRow(
        column(width = 4, checkboxInput("settings_default_report_date_today", "Default report date to today", value = TRUE)),
        column(width = 4, selectInput("settings_default_level", "Default Level", choices = c("No Default" = "", "MLB", "AAA", "AA", "A+", "A", "Rookie", "College", "High School", "International", "Other"))),
        column(width = 4, textInput("settings_default_organization", "Default Organization"))
      ),
      fluidRow(
        column(
          width = 6,
          selectInput(
            "settings_report_mode",
            "Personal Report Mode",
            choices = c(
              "Standard 20-80" = "20_80",
              "Comments Only" = "comments",
              "Tier Prospects (Tier 1-3)" = "tier_prospects"
            ),
            selected = "20_80"
          )
        )
      ),
      actionButton("save_report_defaults_btn", "Save Report Defaults", class = "btn-primary btn-sm")
    ),
    div(
      class = "settings-section",
      h4("5. Notifications"),
      checkboxInput("settings_notify_new_team_report", "Notify me on new team reports", value = TRUE),
      checkboxInput("settings_notify_board_edits", "Notify me on shared board edits", value = TRUE),
      checkboxInput("settings_notify_new_evaluation", "Notify me on new team evaluations", value = TRUE),
      textInput("settings_mute_types", "Mute Types (comma separated)", placeholder = "reports,boards,evaluations"),
      actionButton("save_notification_settings_btn", "Save Notifications", class = "btn-primary btn-sm")
    ),
    div(
      class = "settings-section",
      h4("6. Team Settings (Owner/Admin)"),
      p(class = "settings-note", "Only available in Team Workspace and only for owner/admin."),
      fluidRow(
        column(width = 6, textInput("settings_team_name", "Team Name")),
        column(width = 6, textInput("settings_team_join_code", "Join Code", value = ""))
      ),
      fluidRow(
        column(
          width = 6,
          selectInput(
            "settings_team_report_mode",
            "Team Report Mode",
            choices = c(
              "Standard 20-80" = "20_80",
              "Comments Only" = "comments",
              "Tier Prospects (Tier 1-3)" = "tier_prospects"
            ),
            selected = "20_80"
          )
        ),
        column(
          width = 6,
          br(),
          actionButton("save_team_report_mode_btn", "Save Team Report Mode", class = "btn-primary btn-sm")
        )
      ),
      actionButton("rename_team_btn_settings", "Rename Team", class = "btn-default btn-sm"),
      tags$span(style = "margin-left:8px;"),
      actionButton("rotate_team_code_btn", "Rotate Join Code", class = "btn-warning btn-sm"),
      tags$hr(),
      h5("Members"),
      uiOutput("settings_team_members_ui")
    ),
    div(
      class = "settings-section",
      h4("7. Data & Export"),
      downloadButton("download_my_reports_btn", "Export My Reports"),
      tags$span(style = "margin-left:8px;"),
      downloadButton("download_my_evaluations_btn", "Export My Evaluations"),
      tags$span(style = "margin-left:8px;"),
      downloadButton("download_my_activity_btn", "Export Activity")
    ),
    div(
      class = "settings-section",
      h4("Recent Login/Activity"),
      div(class = "activity-table-wrap", DTOutput("settings_activity_table"))
    )
  )
}

creator_tools_ui <- function() {
  wellPanel(
    h3("CREATOR TOOLS"),
    p("Private leaderboard tools for Lucas."),
    tags$hr(),
    fluidRow(
      column(
        width = 4,
        selectInput("creator_tools_season", "Season", choices = character(0))
      ),
      column(
        width = 4,
        numericInput("creator_tools_min_pa", "Minimum PA", value = 120L, min = 1L, step = 5L)
      ),
      column(
        width = 4,
        selectInput(
          "creator_tools_top_n",
          "Leaderboard Size",
          choices = c("Top 25" = 25L, "Top 50" = 50L, "Top 100" = 100L, "Top 250" = 250L, "Top 500" = 500L),
          selected = 100L
        )
      )
    ),
    fluidRow(
      column(
        width = 4,
        selectInput(
          "creator_tools_graph_metric",
          "Chart Y-Axis Metric",
          choices = c("wOBA (est_woba fallback)" = "woba", "xwOBA (xwoba_bbe)" = "xwoba"),
          selected = "woba"
        )
      )
    ),
    fluidRow(
      column(
        width = 12,
        selectizeInput(
          "creator_tools_player_search_id",
          "Find Hitter (shows where they are on chart + rank)",
          choices = character(0),
          selected = "",
          options = list(placeholder = "Search hitter...", create = FALSE, maxOptions = 5000)
        )
      )
    ),
    textOutput("creator_tools_player_position_text"),
    tags$p(
      class = "text-muted",
      "Leaderboard: MLB hitters ranked by delta between Quality of Contact and Quality of At-Bats (QOC - QAB). Data is cached server-side for fast reloads."
    ),
    div(class = "activity-table-wrap", DTOutput("creator_tools_delta_table")),
    tags$hr(),
    h4("Quadrant / Relationship Charts"),
    p(class = "text-muted", "All charts use the same Season and Minimum PA filters above."),
    plotly::plotlyOutput("creator_tools_qab_woba_plot", height = "430px"),
    tags$br(),
    plotly::plotlyOutput("creator_tools_qoc_woba_plot", height = "430px"),
    tags$br(),
    plotly::plotlyOutput("creator_tools_delta_woba_plot", height = "430px")
  )
}

dev_tools_ui <- function() {
  wellPanel(
    h3("DevTools"),
    p("Available only for Lucas. Lock/unlock user accounts and per-user team access."),
    tags$hr(),
    h4("Account Locks"),
    selectizeInput(
      "dev_user_target",
      "User",
      choices = character(0),
      selected = NULL,
      options = list(placeholder = "Search username...", create = FALSE, maxOptions = 5000)
    ),
    textOutput("dev_user_lock_status"),
    textInput("dev_user_lock_reason", "Reason"),
    actionButton("dev_lock_user_btn", "Lock User", class = "btn-danger btn-sm"),
    tags$span(style = "margin-left:8px;"),
    actionButton("dev_unlock_user_btn", "Unlock User", class = "btn-success btn-sm"),
    tags$hr(),
    h4("Team Access Locks (For Selected User)"),
    selectizeInput(
      "dev_team_target",
      "Team",
      choices = character(0),
      selected = NULL,
      options = list(placeholder = "Choose team membership...", create = FALSE, maxOptions = 5000)
    ),
    textOutput("dev_team_lock_status"),
    textInput("dev_team_lock_reason", "Reason"),
    actionButton("dev_lock_team_btn", "Lock Team Access", class = "btn-danger btn-sm"),
    tags$span(style = "margin-left:8px;"),
    actionButton("dev_unlock_team_btn", "Unlock Team Access", class = "btn-success btn-sm")
  )
}

new_hitter_report_ui <- function() {
  wellPanel(
    h3("New Hitter Report"),
    div(
      class = "lookup-flow-card",
      tags$p("Player Lookup", class = "lookup-flow-title"),
      tags$p("Start with Level, then Organization/Team, then Player Name. Lists narrow automatically.", class = "lookup-flow-sub"),
      fluidRow(
        column(
          width = 4,
          selectInput(
            "h_level",
            "Level",
            choices = c("MLB", "AAA", "AA", "A+", "A", "Rookie", "College", "High School", "International", "Other")
          )
        ),
        column(
          width = 4,
          selectizeInput(
            "h_organization",
            "Organization / Team",
            choices = character(0),
            selected = NULL,
            options = list(
              placeholder = "Filtered by level (or type custom)",
              create = TRUE,
              maxOptions = 3000
            )
          )
        ),
        column(
          width = 4,
          selectizeInput(
            "h_player_name",
            "Player Name",
            choices = character(0),
            selected = NULL,
            options = list(
              placeholder = "Filtered by level/team (or type custom)",
              create = TRUE,
              maxOptions = 4000
            )
          )
        )
      ),
      div(class = "lookup-flow-hint", textOutput("h_lookup_hint", inline = TRUE))
    ),
    selectInput(
      "h_position",
      "Primary Position",
      choices = c("C", "1B", "2B", "3B", "SS", "LF", "CF", "RF", "UTIL")
    ),
    radioButtons("h_bats", "Bats", choices = c("R", "L", "S"), inline = TRUE),
    radioButtons("h_throws", "Throws", choices = c("R", "L"), inline = TRUE),
    fluidRow(
      column(width = 4, textInput("h_height", "Height", placeholder = "6-2")),
      column(width = 4, numericInput("h_weight", "Weight (lbs)", value = NA, min = 80, max = 350, step = 1)),
      column(width = 4, numericInput("h_age", "Age", value = NA, min = 12, max = 50, step = 1))
    ),
    fluidRow(
      column(width = 4, textInput("h_hometown", "Hometown")),
      column(width = 4, textInput("h_state", "State/Province")),
      column(width = 4, textInput("h_country", "Country"))
    ),
    dateInput("h_report_date", "Report Date", value = Sys.Date()),
    uiOutput("h_overall_future_value_ui"),
    uiOutput("h_hit_grade_ui"),
    textAreaInput("h_bat_comment", "Bat Comments", rows = 2),
    uiOutput("h_power_grade_ui"),
    textAreaInput("h_power_comment", "Power Comments", rows = 2),
    uiOutput("h_run_grade_ui"),
    textAreaInput("h_run_comment", "Run Comments", rows = 2),
    uiOutput("h_field_grade_ui"),
    textAreaInput("h_field_comment", "Field Comments", rows = 2),
    uiOutput("h_arm_grade_ui"),
    textAreaInput("h_arm_comment", "Arm Comments", rows = 2),
    textAreaInput("h_notes", "Scouting Notes", rows = 8),
    actionButton("save_hitter_report_btn", "Save Hitter Report", class = "btn-primary")
  )
}

pitcher_custom_pitch_inputs_ui <- function(prefix = "p", slot_count = 6L, defaults = NULL, report_mode = "20_80") {
  n_slots <- suppressWarnings(as.integer(slot_count))
  if (is.na(n_slots) || n_slots < 1L) {
    n_slots <- 6L
  }
  mode_raw <- tolower(trimws(as.character(report_mode)))
  mode <- if (mode_raw %in% c("comments", "tier_prospects", "20_80")) mode_raw else "20_80"

  tier_choice_from_grade <- function(x) {
    txt <- tolower(trimws(as.character(x)))
    token <- gsub("[^a-z0-9]+", "", txt)
    if (token %in% c("tier1", "t1")) return("tier1")
    if (token %in% c("tier2", "t2")) return("tier2")
    if (token %in% c("tier3", "t3")) return("tier3")
    val <- suppressWarnings(as.integer(x))
    if (length(val) == 0L || is.na(val[[1]])) {
      return("tier2")
    }
    if (val[[1]] >= 60L) return("tier1")
    if (val[[1]] >= 45L) return("tier2")
    "tier3"
  }

  slots <- vector("list", n_slots)
  for (i in seq_len(n_slots)) {
    defaults_i <- if (is.list(defaults) && length(defaults) >= i && is.list(defaults[[i]])) defaults[[i]] else list()
    name_raw <- if (!is.null(defaults_i$name) && length(defaults_i$name) > 0L) defaults_i$name[[1]] else ""
    name_val <- trimws(as.character(name_raw))
    grade_raw <- if (!is.null(defaults_i$grade) && length(defaults_i$grade) > 0L) defaults_i$grade[[1]] else NA_integer_
    grade_val <- suppressWarnings(as.integer(grade_raw))
    if (length(grade_val) == 0L || is.na(grade_val)) grade_val <- 50L
    grade_val <- max(20L, min(80L, 5L * round(grade_val / 5L)))
    comment_raw <- if (!is.null(defaults_i$comment) && length(defaults_i$comment) > 0L) defaults_i$comment[[1]] else ""
    comment_val <- trimws(as.character(comment_raw))

    grade_ui <- if (identical(mode, "tier_prospects")) {
      selectInput(
        inputId = paste0(prefix, "_custom_pitch_", i, "_grade"),
        label = "Tier",
        choices = c("Tier 1" = "tier1", "Tier 2" = "tier2", "Tier 3" = "tier3"),
        selected = tier_choice_from_grade(grade_raw)
      )
    } else if (identical(mode, "comments")) {
      NULL
    } else {
      sliderInput(
        inputId = paste0(prefix, "_custom_pitch_", i, "_grade"),
        label = "Grade",
        min = 20,
        max = 80,
        value = grade_val,
        step = 5
      )
    }

    if (identical(mode, "comments")) {
      slots[[i]] <- fluidRow(
        column(
          width = 5,
          textInput(
            inputId = paste0(prefix, "_custom_pitch_", i, "_name"),
            label = paste0("Custom Pitch ", i, " Name"),
            value = name_val,
            placeholder = "e.g., Sweeper, Cutter, Splitter"
          )
        ),
        column(
          width = 7,
          textInput(
            inputId = paste0(prefix, "_custom_pitch_", i, "_comment"),
            label = "Comments",
            value = comment_val,
            placeholder = "Optional pitch notes"
          )
        )
      )
    } else {
      slots[[i]] <- fluidRow(
        column(
          width = 4,
          textInput(
            inputId = paste0(prefix, "_custom_pitch_", i, "_name"),
            label = paste0("Custom Pitch ", i, " Name"),
            value = name_val,
            placeholder = "e.g., Sweeper, Cutter, Splitter"
          )
        ),
        column(
          width = 3,
          grade_ui
        ),
        column(
          width = 5,
          textInput(
            inputId = paste0(prefix, "_custom_pitch_", i, "_comment"),
            label = "Comments",
            value = comment_val,
            placeholder = "Optional pitch notes"
          )
        )
      )
    }
  }

  tagList(slots)
}

new_pitcher_report_ui <- function() {
  wellPanel(
    h3("New Pitcher Report"),
    div(
      class = "lookup-flow-card",
      tags$p("Player Lookup", class = "lookup-flow-title"),
      tags$p("Start with Level, then Organization/Team, then Player Name. Lists narrow automatically.", class = "lookup-flow-sub"),
      fluidRow(
        column(
          width = 4,
          selectInput(
            "p_level",
            "Level",
            choices = c("MLB", "AAA", "AA", "A+", "A", "Rookie", "College", "High School", "International", "Other")
          )
        ),
        column(
          width = 4,
          selectizeInput(
            "p_organization",
            "Organization / Team",
            choices = character(0),
            selected = NULL,
            options = list(
              placeholder = "Filtered by level (or type custom)",
              create = TRUE,
              maxOptions = 3000
            )
          )
        ),
        column(
          width = 4,
          selectizeInput(
            "p_player_name",
            "Player Name",
            choices = character(0),
            selected = NULL,
            options = list(
              placeholder = "Filtered by level/team (or type custom)",
              create = TRUE,
              maxOptions = 4000
            )
          )
        )
      ),
      div(class = "lookup-flow-hint", textOutput("p_lookup_hint", inline = TRUE))
    ),
    selectInput("p_role", "Role", choices = c("Starter", "Reliever", "Swingman")),
    radioButtons("p_throws", "Throws", choices = c("R", "L"), inline = TRUE),
    fluidRow(
      column(width = 4, textInput("p_height", "Height", placeholder = "6-4")),
      column(width = 4, numericInput("p_weight", "Weight (lbs)", value = NA, min = 80, max = 350, step = 1)),
      column(width = 4, numericInput("p_age", "Age", value = NA, min = 12, max = 50, step = 1))
    ),
    fluidRow(
      column(width = 4, textInput("p_hometown", "Hometown")),
      column(width = 4, textInput("p_state", "State/Province")),
      column(width = 4, textInput("p_country", "Country"))
    ),
    dateInput("p_report_date", "Report Date", value = Sys.Date()),
    uiOutput("p_overall_future_value_ui"),
    uiOutput("p_fastball_grade_ui"),
    textAreaInput("p_fastball_comment", "Fastball Comments", rows = 2),
    uiOutput("p_breaking_ball_grade_ui"),
    textAreaInput("p_breaking_ball_comment", "Breaking Ball Comments", rows = 2),
    uiOutput("p_offspeed_grade_ui"),
    textAreaInput("p_offspeed_comment", "Offspeed Comments", rows = 2),
    tags$hr(),
    tags$h4("Additional Custom Pitches"),
    tags$p("Leave name blank to skip a slot."),
    uiOutput("p_custom_pitch_inputs_ui"),
    uiOutput("p_command_grade_ui"),
    textAreaInput("p_command_comment", "Command Comments", rows = 2),
    uiOutput("p_control_grade_ui"),
    textAreaInput("p_control_comment", "Mental Comments", rows = 2),
    textAreaInput("p_notes", "Scouting Notes", rows = 8),
    actionButton("save_pitcher_report_btn", "Save Pitcher Report", class = "btn-primary")
  )
}

view_hitter_reports_ui <- function() {
  wellPanel(
    div(
      class = "reports-shell",
      div(
        class = "reports-filter-rail",
        h4("Filters", class = "reports-filter-title"),
        textInput("hitter_view_search", "Search", value = "", placeholder = "Name / organization / level / position"),
        selectInput("hitter_view_position", "Position", choices = c("All" = ""), selected = ""),
        selectInput("hitter_view_org", "Organization", choices = c("All" = ""), selected = ""),
        selectInput("hitter_view_level", "Level", choices = c("All" = ""), selected = ""),
        actionButton("hitter_view_clear_filters", "Clear Filters", class = "btn-default btn-sm")
      ),
      div(
        class = "reports-main",
        div(
          class = "reports-header-sticky",
          h3("View/Edit Hitter Reports", class = "reports-page-title"),
          p("Click a player row to open full profile + editing. Use the checkbox column for bulk actions.", class = "reports-page-subtitle"),
          div(
            class = "reports-sort-chips",
            radioButtons(
              "hitter_view_sort",
              label = NULL,
              inline = TRUE,
              choiceNames = lapply(
                c("Newest", "Highest Overall", "A-Z", "Organization", "Level"),
                function(lbl) tags$span(lbl)
              ),
              choiceValues = c("newest", "ofv_desc", "name_asc", "org_asc", "level_asc"),
              selected = "newest"
            )
          ),
          div(
            uiOutput("hitter_bulk_actions_ui")
          )
        ),
        div(class = "reports-table-wrap", DTOutput("hitter_reports_table")),
        br(),
        tags$div(
          style = "display:flex; flex-wrap:wrap; gap:8px; align-items:flex-end;",
          tags$div(
            style = "display:flex; gap:8px;",
            actionButton("open_hitter_pdf_packet_export_btn", "Export Selected/Filtered Hitter PDF Packet", class = "btn-primary"),
            downloadButton("download_hitter_reports_btn", "Download Selected/Filtered Hitter Reports")
          )
        )
      )
    )
  )
}

view_pitcher_reports_ui <- function() {
  wellPanel(
    div(
      class = "reports-shell",
      div(
        class = "reports-filter-rail",
        h4("Filters", class = "reports-filter-title"),
        textInput("pitcher_view_search", "Search", value = "", placeholder = "Name / organization / level / position"),
        selectInput("pitcher_view_position", "Position", choices = c("All" = ""), selected = ""),
        selectInput("pitcher_view_org", "Organization", choices = c("All" = ""), selected = ""),
        selectInput("pitcher_view_level", "Level", choices = c("All" = ""), selected = ""),
        actionButton("pitcher_view_clear_filters", "Clear Filters", class = "btn-default btn-sm")
      ),
      div(
        class = "reports-main",
        div(
          class = "reports-header-sticky",
          h3("View/Edit Pitcher Reports", class = "reports-page-title"),
          p("Click a player row to open full profile + editing. Use the checkbox column for bulk actions.", class = "reports-page-subtitle"),
          div(
            class = "reports-sort-chips",
            radioButtons(
              "pitcher_view_sort",
              label = NULL,
              inline = TRUE,
              choiceNames = lapply(
                c("Newest", "Highest Overall", "A-Z", "Organization", "Level"),
                function(lbl) tags$span(lbl)
              ),
              choiceValues = c("newest", "ofv_desc", "name_asc", "org_asc", "level_asc"),
              selected = "newest"
            )
          ),
          div(
            uiOutput("pitcher_bulk_actions_ui")
          )
        ),
        div(class = "reports-table-wrap", DTOutput("pitcher_reports_table")),
        br(),
        tags$div(
          style = "display:flex; flex-wrap:wrap; gap:8px; align-items:flex-end;",
          tags$div(
            style = "display:flex; gap:8px;",
            actionButton("open_pitcher_pdf_packet_export_btn", "Export Selected/Filtered Pitcher PDF Packet", class = "btn-primary"),
            downloadButton("download_pitcher_reports_btn", "Download Selected/Filtered Pitcher Reports")
          )
        )
      )
    )
  )
}

view_boards_ui <- function() {
  div(
    class = "board-layout",
    div(
      class = "board-sidebar",
      h4("Boards", class = "board-sidebar-title"),
      div(
        class = "board-controls",
        selectInput("active_board_id", "Load Board", choices = character(0)),
        actionButton("new_board_btn", "New Board", class = "btn-primary btn-sm"),
        actionButton("rename_board_btn", "Rename Board", class = "btn-default btn-sm"),
        actionButton("export_board_image_btn", "Export Board (PNG)", class = "btn-primary btn-sm"),
        downloadButton("download_board_btn", "Export Board CSV", class = "btn-info btn-sm")
      ),
      tags$hr(style = "margin: 10px 0; border-color: #4f5962;"),
      h4("Filters", class = "board-sidebar-title"),
      div(
        class = "board-filters",
        textInput("board_filter_search", "Search", value = "", placeholder = "Player / org / level"),
        selectInput(
          "board_filter_report_type",
          "Report Type",
          choices = c("All" = "", "Hitter" = "hitter", "Pitcher" = "pitcher"),
          selected = ""
        ),
        selectInput("board_filter_position", "Position", choices = c("All" = ""), selected = ""),
        selectInput("board_filter_level", "Level", choices = c("All" = ""), selected = ""),
        selectInput("board_filter_organization", "Organization", choices = c("All" = ""), selected = ""),
        fluidRow(
          column(
            width = 6,
            selectInput("board_filter_ofv_min", "Min Overall", choices = c("All" = "", stats::setNames(as.character(seq(20, 80, 5)), as.character(seq(20, 80, 5)))), selected = "")
          ),
          column(
            width = 6,
            selectInput("board_filter_ofv_max", "Max Overall", choices = c("All" = "", stats::setNames(as.character(seq(20, 80, 5)), as.character(seq(20, 80, 5)))), selected = "")
          )
        ),
        actionButton("board_clear_filters_btn", "Clear Filters", class = "btn btn-default btn-sm")
      ),
      tags$hr(style = "margin: 10px 0; border-color: #4f5962;"),
      h4("Categories", class = "board-sidebar-title"),
      div(id = "board-tier-nav-list", uiOutput("board_tier_nav_ui")),
      br(),
      actionButton("open_add_tier_modal_btn", "Add Category", class = "btn-warning btn-sm"),
      br(),
      br(),
      div(class = "board-unranked-compact", uiOutput("boards_unranked_ui"))
    ),
      div(
        class = "board-main",
        div(
          class = "board-main-top",
          h3(textOutput("active_board_name", inline = TRUE), class = "board-title"),
          tags$span(textOutput("board_autosave_status", inline = TRUE), class = "board-autosave-status")
        ),
        uiOutput("board_player_meta_ui"),
        uiOutput("boards_bucket_ui")
      ),
    tags$script(
      HTML(
        "
        (function() {
          function sendTierOrder(source, tierIds) {
            if (typeof Shiny === 'undefined' || !Array.isArray(tierIds) || tierIds.length === 0) return;
            Shiny.setInputValue('board_tier_order_drag', {
              source: source,
              tier_ids: tierIds,
              nonce: Date.now()
            }, {priority: 'event'});
          }

          function sidebarTierIds() {
            var rows = document.querySelectorAll('#board-tier-nav-list .board-tier-row[data-tier-id]');
            return Array.prototype.map.call(rows, function(el) { return el.getAttribute('data-tier-id'); });
          }

          function columnTierIds() {
            var cols = document.querySelectorAll('#bucket-list-selfscout_board_group .bucket-list .rank-list-container[id^=\"rank-list-board_tier_\"]');
            return Array.prototype.map.call(cols, function(el) {
              return el.id.replace('rank-list-board_tier_', '');
            });
          }

          function attachSidebarSortable() {
            var sidebar = document.getElementById('board-tier-nav-list');
            if (!sidebar || sidebar.dataset.tierSortableAttached === '1' || typeof Sortable === 'undefined') return;

            Sortable.create(sidebar, {
              animation: 150,
              draggable: '.board-tier-row',
              handle: '.board-tier-name',
              onEnd: function() {
                sendTierOrder('sidebar', sidebarTierIds());
              }
            });

            sidebar.dataset.tierSortableAttached = '1';
          }

          function attachColumnSortable() {
            var colsWrap = document.querySelector('#bucket-list-selfscout_board_group .bucket-list');
            if (!colsWrap || colsWrap.dataset.tierSortableAttached === '1' || typeof Sortable === 'undefined') return;

            Sortable.create(colsWrap, {
              animation: 150,
              draggable: '.rank-list-container[id^=\"rank-list-board_tier_\"]',
              handle: '.rank-list-title',
              onEnd: function() {
                sendTierOrder('columns', columnTierIds());
              }
            });

            colsWrap.dataset.tierSortableAttached = '1';
          }

          function initTierDrag() {
            attachSidebarSortable();
            attachColumnSortable();
          }

          function inBoardsScreen() {
            return !!(
              document.getElementById('board-tier-nav-list') ||
              document.getElementById('bucket-list-selfscout_board_group') ||
              document.getElementById('rank-list-board_unranked')
            );
          }

          function boardFilterValue(id) {
            var el = document.getElementById(id);
            return el ? String(el.value || '').trim() : '';
          }

          function getBoardFilterState() {
            var minTxt = boardFilterValue('board_filter_ofv_min');
            var maxTxt = boardFilterValue('board_filter_ofv_max');
            var minVal = minTxt ? parseInt(minTxt, 10) : null;
            var maxVal = maxTxt ? parseInt(maxTxt, 10) : null;

            return {
              search: boardFilterValue('board_filter_search').toLowerCase(),
              report_type: boardFilterValue('board_filter_report_type').toLowerCase(),
              position: boardFilterValue('board_filter_position').toLowerCase(),
              level: boardFilterValue('board_filter_level').toLowerCase(),
              organization: boardFilterValue('board_filter_organization').toLowerCase(),
              min_ofv: (isNaN(minVal) ? null : minVal),
              max_ofv: (isNaN(maxVal) ? null : maxVal)
            };
          }

          function passesBoardFilters(meta, filters, fallbackText) {
            var name = String((meta && (meta.n || meta.name)) || '');
            var position = String((meta && (meta.p || meta.position)) || '');
            var organization = String((meta && (meta.o || meta.organization)) || '');
            var level = String((meta && (meta.l || meta.level)) || '');
            var reportTypeRaw = String((meta && (meta.t || meta.report_type)) || '');
            var reportType = (reportTypeRaw === 'h') ? 'hitter' : ((reportTypeRaw === 'p') ? 'pitcher' : reportTypeRaw);
            var ofvRaw = (meta && (meta.g !== undefined ? meta.g : meta.overall_future_grade_raw));

            var hay = [name, position, organization, level, reportType, String(fallbackText || '')].join(' ').toLowerCase();
            if (filters.search && hay.indexOf(filters.search) === -1) return false;

            if (filters.report_type && reportType.toLowerCase() !== filters.report_type) return false;
            if (filters.position && position.toLowerCase() !== filters.position) return false;
            if (filters.level && level.toLowerCase() !== filters.level) return false;
            if (filters.organization && organization.toLowerCase() !== filters.organization) return false;

            var ofv = parseInt(ofvRaw, 10);
            if (filters.min_ofv !== null) {
              if (isNaN(ofv) || ofv < filters.min_ofv) return false;
            }
            if (filters.max_ofv !== null) {
              if (isNaN(ofv) || ofv > filters.max_ofv) return false;
            }

            return true;
          }

          function applyBoardFilters() {
            var map = getPlayerMetaMap();
            var filters = getBoardFilterState();
            var items = document.querySelectorAll(
              '#bucket-list-selfscout_board_group .rank-list-item[data-rank-id], #rank-list-board_unranked .rank-list-item[data-rank-id]'
            );

            items.forEach(function(item) {
              var key = item.getAttribute('data-rank-id');
              var meta = key ? (map[key] || {}) : {};
              var show = passesBoardFilters(meta, filters, item.textContent || '');
              if (!show) {
                removeExpand(item);
              }
              item.style.display = show ? '' : 'none';
            });
          }

          var boardFilterApplyTimer = null;
          function queueApplyBoardFilters(delayMs) {
            var wait = (typeof delayMs === 'number' && delayMs >= 0) ? delayMs : 160;
            if (boardFilterApplyTimer) {
              clearTimeout(boardFilterApplyTimer);
            }
            boardFilterApplyTimer = setTimeout(function() {
              applyBoardFilters();
            }, wait);
          }

          function attachBoardFilterHandlers() {
            if (window.__selfScoutBoardFiltersBound) return;
            var ids = [
              'board_filter_search',
              'board_filter_report_type',
              'board_filter_position',
              'board_filter_level',
              'board_filter_organization',
              'board_filter_ofv_min',
              'board_filter_ofv_max'
            ];

            ids.forEach(function(id) {
              var el = document.getElementById(id);
              if (!el) return;
              var ev = (id === 'board_filter_search') ? 'input' : 'change';
              el.addEventListener(ev, queueApplyBoardFilters);
            });

            window.__selfScoutBoardFiltersBound = true;
          }

          function sendOpenProfile(playerKey) {
            if (typeof Shiny === 'undefined' || !playerKey) return;
            Shiny.setInputValue('board_pill_open_profile', {
              player_key: playerKey,
              nonce: Date.now()
            }, {priority: 'event'});
          }

          function sanitizeFileSegment(value) {
            var txt = String(value || '').trim().toLowerCase();
            txt = txt.replace(/[^a-z0-9_-]+/g, '_').replace(/^_+|_+$/g, '');
            if (!txt) txt = 'board';
            return txt;
          }

          function formatDateStamp(dateObj) {
            var d = dateObj || new Date();
            var y = d.getFullYear();
            var m = String(d.getMonth() + 1).padStart(2, '0');
            var day = String(d.getDate()).padStart(2, '0');
            return '' + y + m + day;
          }

          function exportBoardImage() {
            var btn = document.getElementById('export_board_image_btn');
            if (!btn || btn.dataset.busy === '1') return;

            var boardMain = document.querySelector('.board-layout .board-main');
            if (!boardMain) return;

            if (typeof html2canvas === 'undefined') {
              if (typeof Shiny !== 'undefined') {
                Shiny.setInputValue('board_image_export_error', { msg: 'Image export library is unavailable.', nonce: Date.now() }, {priority: 'event'});
              } else {
                alert('Board image export is unavailable.');
              }
              return;
            }

            var boardTitleEl = document.querySelector('.board-title');
            var boardName = boardTitleEl ? String(boardTitleEl.textContent || '').trim() : 'Board';
            if (!boardName) boardName = 'Board';
            var fileName = 'selfscout_board_' + sanitizeFileSegment(boardName) + '_' + formatDateStamp(new Date()) + '.png';

            var prev = null;
            if (boardMain) {
              prev = {
                overflow: boardMain.style.overflow,
                width: boardMain.style.width,
                minWidth: boardMain.style.minWidth
              };
              var expandedWidth = Math.max(boardMain.clientWidth, boardMain.scrollWidth);
              boardMain.style.overflow = 'visible';
              boardMain.style.minWidth = expandedWidth + 'px';
              boardMain.style.width = expandedWidth + 'px';
            }

            btn.dataset.busy = '1';
            btn.disabled = true;

            html2canvas(boardMain, {
              backgroundColor: '#f1f3f5',
              scale: 2,
              useCORS: true,
              logging: false
            }).then(function(canvas) {
              var dataUrl = canvas.toDataURL('image/png');
              var link = document.createElement('a');
              link.href = dataUrl;
              link.download = fileName;
              document.body.appendChild(link);
              link.click();
              document.body.removeChild(link);

              if (typeof Shiny !== 'undefined') {
                Shiny.setInputValue('board_image_exported', {
                  board_name: boardName,
                  file_name: fileName,
                  nonce: Date.now()
                }, {priority: 'event'});
              }
            }).catch(function(err) {
              if (typeof Shiny !== 'undefined') {
                Shiny.setInputValue('board_image_export_error', {
                  msg: (err && err.message) ? String(err.message) : 'Could not export board image.',
                  nonce: Date.now()
                }, {priority: 'event'});
              }
            }).finally(function() {
              if (boardMain && prev) {
                boardMain.style.overflow = prev.overflow || '';
                boardMain.style.width = prev.width || '';
                boardMain.style.minWidth = prev.minWidth || '';
              }
              btn.dataset.busy = '0';
              btn.disabled = false;
            });
          }

          function attachBoardExportHandler() {
            if (window.__selfScoutBoardExportBound) return;
            document.addEventListener('click', function(evt) {
              var btn = evt.target && evt.target.closest ? evt.target.closest('#export_board_image_btn') : null;
              if (!btn) return;
              evt.preventDefault();
              exportBoardImage();
            }, true);
            window.__selfScoutBoardExportBound = true;
          }

          var boardMetaCacheRaw = null;
          var boardMetaCacheObj = {};
          function getPlayerMetaMap() {
            var holder = document.getElementById('board-player-meta');
            if (!holder) return {};
            var raw = holder.getAttribute('data-json') || '{}';
            if (raw === boardMetaCacheRaw) {
              return boardMetaCacheObj;
            }

            try {
              boardMetaCacheObj = JSON.parse(raw) || {};
              boardMetaCacheRaw = raw;
              return boardMetaCacheObj;
            } catch (e) {
              boardMetaCacheRaw = raw;
              boardMetaCacheObj = {};
              return {};
            }
          }

          function inBoardArea(el) {
            return !!(el && (el.closest('#bucket-list-selfscout_board_group') || el.closest('#rank-list-board_unranked')));
          }

          function removeExpand(item) {
            if (!item) return;
            var expand = item.querySelector('.board-pill-expand');
            if (expand) {
              expand.remove();
            }
            item.classList.remove('board-pill-open');
          }

          function closeOtherPills(activeItem) {
            var openItems = document.querySelectorAll(
              '#bucket-list-selfscout_board_group .rank-list-item.board-pill-open, #rank-list-board_unranked .rank-list-item.board-pill-open'
            );
            openItems.forEach(function(node) {
              if (node !== activeItem) {
                removeExpand(node);
              }
            });
          }

          function detailLine(label, value) {
            var row = document.createElement('div');
            row.className = 'board-pill-detail';
            var strong = document.createElement('strong');
            strong.textContent = label + ':';
            row.appendChild(strong);
            row.appendChild(document.createTextNode(' ' + (value || 'N/A')));
            return row;
          }

          function createExpandNode(item) {
            var key = item.getAttribute('data-rank-id');
            var info = getPlayerMetaMap()[key] || {};
            var grade = info.gs || info.overall_future_grade;
            var prospectValueGrade = info.pvg || info.prospect_value_grade || 'PENDING EVALUATION';
            var age = info.a || info.age;
            var country = info.c || info.country;
            var reportDate = info.d || info.report_date;

            var expand = document.createElement('div');
            expand.className = 'board-pill-expand';
            expand.appendChild(detailLine('Overall', grade));
            expand.appendChild(detailLine('PROSPECT VALUE GRADE', prospectValueGrade));
            expand.appendChild(detailLine('Age', age));
            expand.appendChild(detailLine('Country', country));
            expand.appendChild(detailLine('Report Date', reportDate));

            var button = document.createElement('button');
            button.type = 'button';
            button.className = 'btn btn-default btn-xs board-pill-profile-btn';
            button.setAttribute('data-player-key', key);
            button.textContent = 'View Full Profile';
            expand.appendChild(button);
            return expand;
          }

          function togglePill(item) {
            if (!item) return;
            var currentlyOpen = item.classList.contains('board-pill-open');
            closeOtherPills(item);
            if (currentlyOpen) {
              removeExpand(item);
              return;
            }

            removeExpand(item);
            item.appendChild(createExpandNode(item));
            item.classList.add('board-pill-open');
          }

          function attachPillHandlers() {
            if (window.__selfScoutPillHandlersBound) return;

            document.addEventListener('click', function(evt) {
              var profileBtn = evt.target && evt.target.closest ? evt.target.closest('.board-pill-profile-btn[data-player-key]') : null;
              if (profileBtn) {
                evt.preventDefault();
                evt.stopPropagation();
                sendOpenProfile(profileBtn.getAttribute('data-player-key'));
                return;
              }

              var item = evt.target && evt.target.closest ? evt.target.closest('.rank-list-item[data-rank-id]') : null;
              if (!item || !inBoardArea(item)) return;
              if (evt.target.closest('button, a, input, textarea, select')) return;
              togglePill(item);
            }, true);

            document.addEventListener('dblclick', function(evt) {
              var item = evt.target && evt.target.closest ? evt.target.closest('.rank-list-item[data-rank-id]') : null;
              if (!item || !inBoardArea(item)) return;
              if (evt.target.closest('button, a, input, textarea, select')) return;
              evt.preventDefault();
              togglePill(item);
            }, true);

            window.__selfScoutPillHandlersBound = true;
          }

          if (typeof Shiny !== 'undefined') {
            document.addEventListener('shiny:value', function() {
              setTimeout(function() {
                initTierDrag();
                attachBoardFilterHandlers();
                queueApplyBoardFilters(0);
              }, 0);
            });
          }

          attachPillHandlers();
          attachBoardExportHandler();
          setInterval(function() {
            if (!inBoardsScreen()) return;
            initTierDrag();
            attachBoardFilterHandlers();
            queueApplyBoardFilters(0);
          }, 3000);
        })();
        "
      )
    )
  )
}

roster_builder_ui <- function() {
  div(
    id = "roster_builder_root",
    class = "roster-builder-layout",
    div(
      class = "roster-builder-sidebar",
      h4("Depth Chart Pool", class = "board-sidebar-title"),
      selectInput("active_roster_board_id", "Roster Board", choices = c()),
      div(
        class = "roster-board-actions",
        actionButton("create_roster_board_btn", "New Roster", class = "btn-primary btn-sm"),
        actionButton("rename_roster_board_btn", "Rename", class = "btn-default btn-sm")
      ),
      textInput(
        "roster_placeholder_name",
        "Current Roster Player Name",
        value = "",
        placeholder = "Type player name"
      ),
      selectInput(
        "roster_placeholder_position",
        "Position",
        choices = c(
          "C" = "C",
          "1B" = "1B",
          "2B" = "2B",
          "3B" = "3B",
          "SS" = "SS",
          "LF" = "LF",
          "CF" = "CF",
          "RF" = "RF",
          "SP" = "SP",
          "RP" = "RP",
          "Swingman (SP/RP)" = "SWING"
        ),
        selected = "SS"
      ),
      actionButton("roster_preload_add_btn", "Add Current Player", class = "btn-success btn-sm"),
      tags$hr(style = "margin: 10px 0; border-color: rgba(255,255,255,0.2);"),
      textInput("roster_filter_search", "Search", value = "", placeholder = "Name / position / org"),
      selectInput(
        "roster_filter_group",
        "Group",
        choices = c(
          "All" = "all",
          "Infielders" = "if",
          "Outfielders" = "of",
          "Catchers" = "c",
          "Starting Pitchers" = "sp",
          "Relievers" = "rp",
          "Swingmen" = "swing"
        ),
        selected = "all"
      ),
      numericInput(
        "roster_limit_total",
        "Roster Limit",
        value = 26,
        min = 1,
        max = 80,
        step = 1
      ),
      numericInput(
        "roster_limit_pitchers",
        "Pitcher Max",
        value = 14,
        min = 0,
        max = 40,
        step = 1
      ),
      p("Drag players from this pool into position depth-chart boxes on the field.", class = "roster-filter-note"),
      div(
        id = "roster_unassigned_host",
        class = "roster-pool-host",
        uiOutput("roster_unassigned_ui")
      )
    ),
    div(
      class = "roster-builder-main",
      div(
        class = "roster-builder-header",
        h3(textOutput("active_roster_board_name", inline = TRUE)),
        p("Drag/drop any player into any depth-chart box."),
        div(class = "roster-autosave-status", textOutput("roster_autosave_status", inline = TRUE)),
        div(class = "roster-limit-status", textOutput("roster_limit_status", inline = TRUE))
      ),
      div(
        class = "roster-field-wrapper",
        uiOutput("roster_field_slots_ui")
      )
    ),
    tags$script(
      HTML(
        "
        (function() {
          function inRosterBuilder() {
            return !!document.getElementById('roster_builder_root');
          }

          function isPitchingGroup(groupVal) {
            return groupVal === 'sp' || groupVal === 'rp' || groupVal === 'swing';
          }

          function passesRosterPoolFilter(pill, searchTxt, groupVal) {
            if (!pill) return false;
            var hay = String(pill.getAttribute('data-search') || '').toLowerCase();
            var g = String(pill.getAttribute('data-roster-group') || '').toLowerCase();
            if (searchTxt && hay.indexOf(searchTxt) === -1) return false;
            if (!groupVal || groupVal === 'all') return true;
            if (groupVal === 'pitcher') return isPitchingGroup(g);
            return g === groupVal;
          }

          function applyRosterPoolFilters() {
            if (!inRosterBuilder()) return;
            var searchEl = document.getElementById('roster_filter_search');
            var groupEl = document.getElementById('roster_filter_group');
            var pool = document.getElementById('roster_unassigned');
            if (!pool) return;
            var searchTxt = searchEl ? String(searchEl.value || '').trim().toLowerCase() : '';
            var groupVal = groupEl ? String(groupEl.value || 'all').trim().toLowerCase() : 'all';

            var pills = pool.querySelectorAll('.roster-pill[data-player-key]');
            pills.forEach(function(pill) {
              pill.style.display = passesRosterPoolFilter(pill, searchTxt, groupVal) ? '' : 'none';
            });
          }

          function collectRosterLayoutState() {
            var out = { slots: {}, unassigned: [] };
            var lists = document.querySelectorAll('#roster_builder_root .roster-sortable[data-slot-id]');
            lists.forEach(function(listEl) {
              var slotId = String(listEl.getAttribute('data-slot-id') || '').trim();
              if (!slotId) return;
              var keys = [];
              var pills = listEl.querySelectorAll('.roster-pill[data-player-key]');
              pills.forEach(function(pill) {
                var key = String(pill.getAttribute('data-player-key') || '').trim();
                if (key) keys.push(key);
              });
              out.slots[slotId] = keys;
            });
            out.unassigned = out.slots.unassigned || [];
            return out;
          }

          function sendRosterLayoutState() {
            if (typeof Shiny === 'undefined') return;
            var payload = collectRosterLayoutState();
            Shiny.setInputValue('roster_layout_payload', {
              slots: payload.slots,
              unassigned: payload.unassigned,
              nonce: Date.now()
            }, {priority: 'event'});
          }

          function sendRosterLimitViolation(message) {
            if (typeof Shiny === 'undefined') return;
            var now = Date.now();
            if (window.__selfScoutRosterLimitViolationAt && (now - window.__selfScoutRosterLimitViolationAt) < 650) {
              return;
            }
            window.__selfScoutRosterLimitViolationAt = now;
            Shiny.setInputValue('roster_limit_violation', {
              msg: String(message || 'Roster limit reached.'),
              nonce: now
            }, {priority: 'event'});
          }

          function parseLimitValue(inputId, fallbackVal) {
            var el = document.getElementById(inputId);
            if (!el) return fallbackVal;
            var value = parseInt(String(el.value || ''), 10);
            if (!isFinite(value)) return fallbackVal;
            return value;
          }

          function countAssignedRoster() {
            var total = 0;
            var pitchers = 0;
            var pills = document.querySelectorAll('#roster_builder_root .roster-sortable[data-slot-id]:not([data-slot-id=\"unassigned\"]) .roster-pill[data-player-key]');
            pills.forEach(function(pill) {
              total += 1;
              var g = String(pill.getAttribute('data-roster-group') || '').toLowerCase();
              if (isPitchingGroup(g)) pitchers += 1;
            });
            return { total: total, pitchers: pitchers };
          }

          function canDropInSlot(toEl, dragEl, fromEl, options) {
            var g = String((dragEl && dragEl.getAttribute('data-roster-group')) || '').toLowerCase();
            var toSlotId = String((toEl && toEl.getAttribute('data-slot-id')) || '').toLowerCase();
            var fromSlotId = String((fromEl && fromEl.getAttribute('data-slot-id')) || '').toLowerCase();
            var alreadyMoved = !!(options && options.alreadyMoved);

            // Enforce limits only when adding from Unassigned to an assigned slot.
            if (toSlotId !== 'unassigned' && fromSlotId === 'unassigned') {
              var totalLimit = parseLimitValue('roster_limit_total', 26);
              var pitcherLimit = parseLimitValue('roster_limit_pitchers', 14);
              if (!isFinite(totalLimit) || totalLimit < 1) totalLimit = 26;
              if (!isFinite(pitcherLimit) || pitcherLimit < 0) pitcherLimit = 14;
              if (pitcherLimit > totalLimit) pitcherLimit = totalLimit;

              var counts = countAssignedRoster();
              var deltaTotal = alreadyMoved ? 0 : 1;
              var deltaPitchers = alreadyMoved ? 0 : (isPitchingGroup(g) ? 1 : 0);

              if ((counts.total + deltaTotal) > totalLimit) {
                sendRosterLimitViolation('Roster limit reached (' + counts.total + '/' + totalLimit + ').');
                return false;
              }
              if ((counts.pitchers + deltaPitchers) > pitcherLimit) {
                sendRosterLimitViolation('Pitcher max reached (' + counts.pitchers + '/' + pitcherLimit + ').');
                return false;
              }
            }

            return true;
          }

          function initRosterSortables() {
            if (!inRosterBuilder()) return;
            var lists = document.querySelectorAll('#roster_builder_root .roster-sortable[data-slot-id]');

            // Primary engine: SortableJS
            if (typeof Sortable !== 'undefined') {
              lists.forEach(function(el) {
                if (el.dataset.sortableAttached === '1') return;
                Sortable.create(el, {
                  group: {
                    name: 'selfscout_roster_group',
                    pull: true,
                    put: function(to, from, dragEl) {
                      return canDropInSlot(to.el, dragEl, from.el);
                    }
                  },
                  animation: 120,
                  draggable: '.roster-pill',
                  ghostClass: 'sortable-ghost',
                  onEnd: function() {
                    applyRosterPoolFilters();
                    sendRosterLayoutState();
                  },
                  onAdd: function() {
                    applyRosterPoolFilters();
                    sendRosterLayoutState();
                  },
                  onRemove: function() {
                    applyRosterPoolFilters();
                    sendRosterLayoutState();
                  }
                });
                el.dataset.sortableAttached = '1';
              });
              return;
            }

            // Fallback engine: jQuery UI sortable (ships with Shiny)
            if (typeof window.jQuery === 'undefined' || !window.jQuery.fn || typeof window.jQuery.fn.sortable !== 'function') {
              return;
            }
            var $ = window.jQuery;
            lists.forEach(function(el) {
              if (el.dataset.sortableAttached === '1') return;
              $(el).sortable({
                connectWith: '#roster_builder_root .roster-sortable[data-slot-id]',
                items: '.roster-pill',
                placeholder: 'sortable-ghost',
                forcePlaceholderSize: true,
                tolerance: 'pointer',
                start: function(evt, ui) {
                  if (ui && ui.placeholder && ui.item) {
                    ui.placeholder.height(ui.item.outerHeight());
                  }
                },
                receive: function(evt, ui) {
                  if (!canDropInSlot(
                    this,
                    ui && ui.item ? ui.item[0] : null,
                    ui && ui.sender ? ui.sender[0] : null,
                    { alreadyMoved: true }
                  )) {
                    if (ui && ui.sender && ui.sender.sortable) {
                      ui.sender.sortable('cancel');
                    }
                    return;
                  }
                  applyRosterPoolFilters();
                  sendRosterLayoutState();
                },
                update: function(evt, ui) {
                  if (!ui || !ui.item) return;
                  var parent = ui.item.parent();
                  if (parent && parent.length > 0 && parent[0] === this) {
                    applyRosterPoolFilters();
                    sendRosterLayoutState();
                  }
                }
              }).disableSelection();
              el.dataset.sortableAttached = '1';
            });
          }

          function attachRosterFilterHandlers() {
            var searchEl = document.getElementById('roster_filter_search');
            var groupEl = document.getElementById('roster_filter_group');
            if (searchEl && searchEl.dataset.rosterFilterBound !== '1') {
              searchEl.addEventListener('input', applyRosterPoolFilters);
              searchEl.dataset.rosterFilterBound = '1';
            }
            if (groupEl && groupEl.dataset.rosterFilterBound !== '1') {
              groupEl.addEventListener('change', applyRosterPoolFilters);
              groupEl.dataset.rosterFilterBound = '1';
            }
          }

          setInterval(function() {
            if (!inRosterBuilder()) return;
            initRosterSortables();
            attachRosterFilterHandlers();
            applyRosterPoolFilters();
          }, 500);
        })();
        "
      )
    )
  )
}

pdf_exporter_ui <- function() {
  div(
    class = "pdf-export-layout",
    div(
      class = "pdf-export-sidebar",
      h4("Filters", class = "board-sidebar-title"),
      textInput("pdf_filter_search", "Search", value = "", placeholder = "Name / org / level"),
      selectInput(
        "pdf_filter_report_type",
        "Report Type",
        choices = c("All" = "", "Hitter" = "hitter", "Pitcher" = "pitcher"),
        selected = ""
      ),
      selectInput("pdf_filter_position", "Position", choices = c("All" = ""), selected = ""),
      selectInput("pdf_filter_level", "Level", choices = c("All" = ""), selected = ""),
      selectInput("pdf_filter_organization", "Organization", choices = c("All" = ""), selected = ""),
      actionButton("pdf_select_all_filtered_btn", "Select Filtered", class = "btn-primary btn-sm"),
      tags$span(style = "margin-left: 6px;"),
      actionButton("pdf_clear_filtered_btn", "Clear Filtered", class = "btn-default btn-sm"),
      br(),
      br(),
      actionButton("pdf_clear_all_btn", "Clear All", class = "btn-warning btn-sm")
    ),
    div(
      class = "pdf-export-main",
      h3("PDF Exporter", class = "pdf-export-title"),
      p("Prospects are listed alphabetically. Check players to include in the PDF packet."),
      div(textOutput("pdf_export_selection_text", inline = TRUE), style = "font-weight:700; margin-bottom:8px;"),
      div(class = "pdf-export-checklist", uiOutput("pdf_export_checklist_ui")),
      br(),
      actionButton("open_prospect_pdf_packet_export_btn", "Export Selected PDF Packet", class = "btn-success")
    )
  )
}

view_map_ui <- function() {
  wellPanel(
    h3("Player Location Map"),
    p("Search any place with geocoder suggestions, then explore player markers by hometown/state/country."),
    fluidRow(
      column(
        width = 8,
        selectizeInput(
          "map_location_search",
          "Location Search",
          choices = NULL,
          selected = NULL,
          options = list(
            placeholder = "Type country, state, or hometown...",
            valueField = "value",
            labelField = "label",
            searchField = "label",
            maxOptions = 8,
            create = FALSE,
            load = I(
              "function(query, callback) {
                if (!query || query.length < 2) return callback();
                var url = 'https://nominatim.openstreetmap.org/search?format=jsonv2&addressdetails=0&limit=8&q=' + encodeURIComponent(query);
                fetch(url)
                  .then(function(r) { return r.json(); })
                  .then(function(res) {
                    var out = (res || []).map(function(row) {
                      return {
                        value: String(row.lat) + ',' + String(row.lon),
                        label: row.display_name
                      };
                    });
                    callback(out);
                  })
                  .catch(function() { callback(); });
              }"
            )
          )
        )
      ),
      column(
        width = 4,
        br(),
        actionButton("map_geocode_missing_btn", "Geocode Missing Locations", class = "btn-warning"),
        br(),
        br(),
        actionButton("map_reset_view_btn", "Reset Map View", class = "btn-default")
      )
    ),
    leafletOutput("player_location_map", height = "640px"),
    br(),
    uiOutput("map_selected_player_ui")
  )
}

hitter_profile_ui <- function() {
  wellPanel(
    div(
      class = "profile-actions-bar",
      actionButton("back_to_hitter_reports_btn", "Back to Hitter Reports", class = "btn-default"),
      actionButton("open_hitter_profile_pdf_export_btn", "Export Report PDF", class = "btn-success"),
      actionButton("edit_hitter_profile_btn", "Edit Report", class = "btn-primary"),
      actionButton("delete_hitter_profile_btn", "Delete Report", class = "btn-warning"),
      actionButton("open_hitter_video_library_btn", "Open Video Library", class = "btn-info")
    ),
    uiOutput("hitter_profile_content")
  )
}

pitcher_profile_ui <- function() {
  wellPanel(
    div(
      class = "profile-actions-bar",
      actionButton("back_to_pitcher_reports_btn", "Back to Pitcher Reports", class = "btn-default"),
      actionButton("open_pitcher_profile_pdf_export_btn", "Export Report PDF", class = "btn-success"),
      actionButton("edit_pitcher_profile_btn", "Edit Report", class = "btn-primary"),
      actionButton("delete_pitcher_profile_btn", "Delete Report", class = "btn-warning"),
      actionButton("open_pitcher_game_entry_btn", "GAME ENTRY", class = "btn-info")
    ),
    uiOutput("pitcher_profile_content")
  )
}

pitcher_game_entry_ui <- function() {
  wellPanel(
    div(
      class = "profile-actions-bar",
      actionButton("back_to_pitcher_profile_from_game_entry_btn", "Back to Pitcher Profile", class = "btn-default"),
      actionButton("pitcher_game_entry_new_game_btn", "Start New Game", class = "btn-success"),
      actionButton("pitcher_game_entry_end_game_btn", "END GAME", class = "btn-primary"),
      actionButton("pitcher_game_entry_undo_btn", "Undo Last Pitch", class = "btn-warning"),
      actionButton("pitcher_game_entry_delete_btn", "Delete Game Entry", class = "btn-danger")
    ),
    tags$h3(textOutput("pitcher_game_entry_player_title", inline = TRUE), style = "margin-top: 0;"),
    uiOutput("pitcher_game_entry_session_buttons_ui"),
    tags$br(),
    fluidRow(
      column(
        width = 8,
        selectInput("pitcher_game_entry_session_select", "Game Selector", choices = c("Loading..." = ""))
      ),
      column(
        width = 4,
        tags$div(style = "margin-top:28px; color:#4b6076; font-size:12px;", "Switch between logged games for this pitcher.")
      )
    ),
    fluidRow(
      column(
        width = 3,
        dateInput("pitcher_game_entry_game_date", "Game Date", value = Sys.Date())
      ),
      column(
        width = 5,
        textInput("pitcher_game_entry_opponent", "Opponent", value = "")
      ),
      column(
        width = 2,
        numericInput("pitcher_game_entry_inning", "Inning", value = 1, min = 1, max = 30, step = 1)
      ),
      column(
        width = 2,
        br(),
        actionButton("pitcher_game_entry_save_meta_btn", "Save", class = "btn-primary btn-sm")
      )
    ),
    tags$hr(style = "margin-top:8px; margin-bottom:10px;"),
    fluidRow(
      column(
        width = 7,
        tags$h4("Full Game Pitch Chart"),
        tags$small("Pitcher-mound view: LHH is left side of screen, RHH is right side."),
        plotOutput("pitcher_game_entry_zone_plot", height = "700px", click = "pitcher_game_entry_zone_click")
      ),
      column(
        width = 5,
        tags$h4("Count / Batter Side"),
        uiOutput("pitcher_game_entry_count_status_ui"),
        radioButtons(
          "pitcher_game_entry_batter_side_toggle",
          "Batter Side",
          choices = c("LHH" = "L", "RHH" = "R"),
          selected = "R",
          inline = TRUE
        ),
        uiOutput("pitcher_game_entry_pending_form_ui"),
        tags$hr(),
        tags$h4("Current At-Bat Pitches"),
        uiOutput("pitcher_game_entry_ab_pitch_table_ui"),
        tags$hr(),
        tags$h4("Game Review Filters"),
        selectInput("pitcher_game_entry_filter_ab", "At-Bat", choices = c("All ABs" = "ALL"), selected = "ALL"),
        selectInput("pitcher_game_entry_filter_inning", "Inning", choices = c("All Innings" = "ALL"), selected = "ALL"),
        selectInput("pitcher_game_entry_filter_tto", "Time Through Order", choices = c("All Times Through" = "ALL"), selected = "ALL"),
        selectInput("pitcher_game_entry_filter_side", "Batter Side", choices = c("All Sides" = "ALL", "LHH" = "L", "RHH" = "R"), selected = "ALL"),
        selectInput("pitcher_game_entry_filter_pitch_type", "Pitch Type", choices = c("All Pitch Types" = "ALL"), selected = "ALL"),
        downloadButton("download_pitcher_game_entry_csv_btn", "Export Filtered Game Entry CSV", class = "btn-info btn-sm"),
        tags$br(), tags$br(),
        uiOutput("pitcher_game_entry_stats_ui"),
        tags$br(),
        uiOutput("pitcher_game_entry_pitch_type_stats_ui"),
        tags$hr(),
        tags$h4("At-Bat Log"),
        uiOutput("pitcher_game_entry_ab_log_ui")
      )
    )
  )
}

pitcher_game_entry_view_ui <- function() {
  wellPanel(
    div(
      class = "profile-actions-bar",
      actionButton("back_from_pitcher_game_entry_view_btn", "Back", class = "btn-default"),
      actionButton("open_pitcher_game_entry_from_view_btn", "Open In Game Entry Logger", class = "btn-primary"),
      downloadButton("download_pitcher_game_entry_view_csv_btn", "Export This Game CSV", class = "btn-info")
    ),
    tags$h3(textOutput("pitcher_game_entry_view_title", inline = TRUE), style = "margin-top:0;"),
    uiOutput("pitcher_game_entry_view_meta_ui"),
    tags$hr(style = "margin-top:8px; margin-bottom:10px;"),
    plotOutput("pitcher_game_entry_view_plot", height = "780px"),
    tags$br(),
    fluidRow(
      column(
        width = 6,
        uiOutput("pitcher_game_entry_view_stats_ui")
      ),
      column(
        width = 6,
        uiOutput("pitcher_game_entry_view_pitch_type_stats_ui")
      )
    ),
    tags$br(),
    tags$h4("Pitch Log"),
    uiOutput("pitcher_game_entry_view_feed_ui"),
    tags$hr(),
    tags$h4("At-Bat Log"),
    uiOutput("pitcher_game_entry_view_ab_log_ui")
  )
}
