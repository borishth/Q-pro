const PptxGenJS = require('pptxgenjs');

const pres = new PptxGenJS();
pres.layout = 'LAYOUT_16x9';

const THEME = {
  primary: "065A82",
  secondary: "F96167",
  accent: "F9E795",
  dark: "1E2761",
  light: "F5F5F5",
  text: "2C3E50",
  success: "27AE60",
  warning: "E74C3C"
};

// Slide 1: Title
let slide = pres.addSlide();
slide.background = { color: THEME.primary };
slide.addText("Q-Pro Application", {
  x: 0.5, y: 1.5, w: 9, h: 1,
  fontSize: 72, bold: true, color: "FFFFFF", align: "left"
});
slide.addText("Construction Quality Inspection System", {
  x: 0.5, y: 2.7, w: 9, h: 0.8,
  fontSize: 32, color: THEME.accent, align: "left"
});
slide.addText("Application Architecture, Logic & Features", {
  x: 0.5, y: 3.8, w: 9, h: 0.5,
  fontSize: 18, color: "FFFFFF", italic: true, align: "left"
});

// Slide 2: Project Overview
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Project Overview: Q-Pro", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.2, w: 4.3, h: 3.8,
  fill: { color: THEME.primary }
});
slide.addText("Current State", {
  x: 0.5, y: 1.4, w: 4.3, h: 0.5,
  fontSize: 16, bold: true, color: "FFFFFF"
});
slide.addText("Flutter Mobile App\nChecklist system\nOffline-first approach\nLocal SQLite DB\nSync capabilities", {
  x: 0.7, y: 2.1, w: 3.9, h: 2.6,
  fontSize: 12, color: "FFFFFF", valign: "top"
});

slide.addShape(pres.ShapeType.roundRect, {
  x: 5.2, y: 1.2, w: 4.3, h: 3.8,
  fill: { color: THEME.secondary }
});
slide.addText("Target Features", {
  x: 5.2, y: 1.4, w: 4.3, h: 0.5,
  fontSize: 16, bold: true, color: "FFFFFF"
});
slide.addText("Approval workflow\nPhoto capture\nReal-time sync\nNotifications\nAnalytics dashboard", {
  x: 5.4, y: 2.1, w: 3.9, h: 2.6,
  fontSize: 12, color: "FFFFFF", valign: "top"
});

// Slide 3: Application Stack
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Technology Stack - Q-Pro", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

const stack = [
  { layer: "Frontend", tech: "Flutter (Dart) - Cross-platform mobile" },
  { layer: "Local Storage", tech: "SQLite for offline data persistence" },
  { layer: "State Mgmt", tech: "Provider/Riverpod for app state" },
  { layer: "Backend", tech: "REST API (Node.js or Django)" },
  { layer: "Cloud DB", tech: "PostgreSQL/Firebase for sync" }
];

let y = 1.3;
stack.forEach((item) => {
  slide.addShape(pres.ShapeType.roundRect, {
    x: 0.5, y: y, w: 9, h: 0.6,
    fill: { color: THEME.light },
    line: { color: THEME.primary, width: 1 }
  });
  slide.addText(item.layer, {
    x: 0.7, y: y + 0.1, w: 2.0, h: 0.4,
    fontSize: 11, bold: true, color: THEME.primary
  });
  slide.addText(item.tech, {
    x: 2.9, y: y + 0.1, w: 6.4, h: 0.4,
    fontSize: 11, color: THEME.text
  });
  y += 0.7;
});

// Slide 4: Inspection Workflow
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Inspection Workflow - How Users Use Q-Pro", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

const workflow = [
  { num: "1", title: "Create New\nInspection", desc: "Select project\nChoose inspection type\nSet location" },
  { num: "2", title: "Answer\nChecklist", desc: "Multi-stage questions\nYes/No/Skip options\nAdd remarks" },
  { num: "3", title: "Capture\nEvidence", desc: "Take photos\nAdd witness info\nGeolocation stamp" },
  { num: "4", title: "Submit &\nReview", desc: "Validate data\nCheck completeness\nSend for approval" }
];

let xPos = 0.5;
workflow.forEach((step) => {
  slide.addShape(pres.ShapeType.roundRect, {
    x: xPos, y: 1.3, w: 2.0, h: 3.2,
    fill: { color: THEME.light },
    line: { color: THEME.primary, width: 2 }
  });
  slide.addText(step.num, {
    x: xPos + 0.3, y: 1.5, w: 1.4, h: 0.4,
    fontSize: 28, bold: true, color: THEME.secondary
  });
  slide.addText(step.title, {
    x: xPos + 0.2, y: 2.0, w: 1.6, h: 0.6,
    fontSize: 10, bold: true, color: THEME.primary, align: "center"
  });
  slide.addText(step.desc, {
    x: xPos + 0.15, y: 2.75, w: 1.7, h: 1.6,
    fontSize: 8, color: THEME.text, align: "center", valign: "middle"
  });
  xPos += 2.25;
});

// Slide 5: Checklist System
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Checklist Logic - Multi-Stage Questions", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

const stages = [
  { stage: "PRE Stage", content: "Pre-inspection checks\nSurface preparation\nMaterial verification\nSetup validation" },
  { stage: "DURING Stage", content: "Work progress checks\nQuality verification\nCompliance monitoring\nPhotograph evidence" },
  { stage: "POST Stage", content: "Finishing checks\nFinal inspection\nDefect assessment\nApproval decision" }
];

xPos = 0.5;
stages.forEach((stage) => {
  slide.addShape(pres.ShapeType.roundRect, {
    x: xPos, y: 1.3, w: 2.9, h: 3.2,
    fill: { color: THEME.accent },
    line: { color: THEME.primary, width: 2 }
  });
  slide.addText(stage.stage, {
    x: xPos, y: 1.5, w: 2.9, h: 0.4,
    fontSize: 12, bold: true, color: "FFFFFF", align: "center"
  });
  slide.addText(stage.content, {
    x: xPos + 0.2, y: 2.1, w: 2.5, h: 2.2,
    fontSize: 9, color: THEME.dark, align: "center", valign: "top"
  });
  xPos += 3.1;
});

// Slide 6: Data Model
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Data Model - Q-Pro Database Schema", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

const tables = [
  { name: "Inspections", icon: "📋", fields: "ID, ProjectID, Type, Status, CreatedAt, UpdatedAt" },
  { name: "Questions", icon: "❓", fields: "ID, InspectionID, Stage, QuestionText, Type" },
  { name: "Answers", icon: "✓", fields: "ID, QuestionID, Answer, Remarks, Photos, Timestamp" },
  { name: "Approvals", icon: "✅", fields: "ID, InspectionID, Status, Approver, Date, Comments" },
  { name: "SyncLog", icon: "🔄", fields: "ID, Action, Status, Timestamp, Retry_Count" }
];

let yy = 1.3;
tables.forEach((table) => {
  slide.addShape(pres.ShapeType.roundRect, {
    x: 0.5, y: yy, w: 9, h: 0.65,
    fill: { color: THEME.light },
    line: { color: THEME.primary, width: 1 }
  });
  slide.addText(`${table.icon} ${table.name}`, {
    x: 0.7, y: yy + 0.1, w: 1.8, h: 0.45,
    fontSize: 11, bold: true, color: THEME.primary
  });
  slide.addText(table.fields, {
    x: 2.7, y: yy + 0.1, w: 6.6, h: 0.45,
    fontSize: 10, color: THEME.text
  });
  yy += 0.75;
});

// Slide 7: Offline-First Architecture
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Offline-First Architecture", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.3, w: 4.3, h: 3.2,
  fill: { color: THEME.light },
  line: { color: THEME.primary, width: 2 }
});
slide.addText("📱 Local-First", {
  x: 0.6, y: 1.5, w: 4.1, h: 0.4,
  fontSize: 13, bold: true, color: THEME.primary
});
slide.addText("All data stored locally\nFull app works offline\nNo network dependency\nQueueing mechanism\nConflict detection", {
  x: 0.7, y: 2.0, w: 4.0, h: 2.3,
  fontSize: 11, color: THEME.text, valign: "top"
});

slide.addShape(pres.ShapeType.roundRect, {
  x: 5.2, y: 1.3, w: 4.3, h: 3.2,
  fill: { color: THEME.light },
  line: { color: THEME.secondary, width: 2 }
});
slide.addText("☁️ Sync Strategy", {
  x: 5.3, y: 1.5, w: 4.1, h: 0.4,
  fontSize: 13, bold: true, color: THEME.secondary
});
slide.addText("Auto-detect connection\nBatch upload changes\nMerge with server\nResolve conflicts\nNotify user status", {
  x: 5.4, y: 2.0, w: 4.0, h: 2.3,
  fontSize: 11, color: THEME.text, valign: "top"
});

// Slide 8: Approval Workflow
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Approval & Notification Flow", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

const approvalFlow = [
  "Inspector submits completed inspection",
  "System validates all required fields",
  "Agency receives notification for review",
  "Agency can PASS or request improvements",
  "If FAIL: Inspector notified & can resubmit",
  "Final approval sent to all stakeholders"
];

yy = 1.3;
approvalFlow.forEach((step, idx) => {
  const colors = [THEME.secondary, THEME.accent, THEME.primary, THEME.warning, THEME.secondary, THEME.success];
  slide.addShape(pres.ShapeType.roundRect, {
    x: 0.5, y: yy, w: 9, h: 0.55,
    fill: { color: colors[idx] },
    line: { width: 0 }
  });
  slide.addText(`${idx + 1}. ${step}`, {
    x: 0.7, y: yy + 0.05, w: 8.6, h: 0.45,
    fontSize: 12, color: "FFFFFF", valign: "middle"
  });
  yy += 0.65;
});

// Slide 9: Key Features Implemented
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Core Features - Current & Planned", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

const features = [
  { icon: "✅", title: "Checklists", status: "Done" },
  { icon: "📸", title: "Photo Capture", status: "Done" },
  { icon: "🔄", title: "Offline Sync", status: "In Progress" },
  { icon: "✍️", title: "Approval Workflow", status: "Planned" },
  { icon: "🔔", title: "Notifications", status: "Planned" },
  { icon: "📊", title: "Analytics", status: "Planned" }
];

let xx = 0.5;
let yyOffset = 1.3;
features.forEach((feature, idx) => {
  if (idx === 3) {
    xx = 0.5;
    yyOffset += 1.8;
  }

  const statusColor = feature.status === "Done" ? THEME.success : feature.status === "In Progress" ? THEME.accent : THEME.warning;

  slide.addShape(pres.ShapeType.roundRect, {
    x: xx, y: yyOffset, w: 3.0, h: 1.6,
    fill: { color: THEME.light },
    line: { color: statusColor, width: 2 }
  });
  slide.addText(feature.icon, {
    x: xx + 0.2, y: yyOffset + 0.1, w: 0.5, h: 0.4,
    fontSize: 20
  });
  slide.addText(feature.title, {
    x: xx + 0.8, y: yyOffset + 0.1, w: 2.0, h: 0.35,
    fontSize: 11, bold: true, color: THEME.primary
  });
  slide.addText(feature.status, {
    x: xx + 0.2, y: yyOffset + 0.85, w: 2.6, h: 0.6,
    fontSize: 10, bold: true, color: statusColor, align: "center"
  });

  xx += 3.2;
});

// Slide 10: Technical Challenges & Solutions
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Technical Challenges Faced", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

const techChallenges = [
  { problem: "Offline Data Sync", solution: "Timestamp-based versioning & conflict detection" },
  { problem: "Photo Management", solution: "Compression + S3 cloud storage integration" },
  { problem: "Network Reliability", solution: "Exponential backoff retry with queue persistence" },
  { problem: "Data Consistency", solution: "Transaction-based sync with rollback capability" }
];

yy = 1.3;
techChallenges.forEach((challenge) => {
  slide.addShape(pres.ShapeType.roundRect, {
    x: 0.5, y: yy, w: 9, h: 0.75,
    fill: { color: THEME.light },
    line: { color: THEME.secondary, width: 1 }
  });
  slide.addText(`⚠️ ${challenge.problem}`, {
    x: 0.7, y: yy + 0.1, w: 3.8, h: 0.5,
    fontSize: 11, bold: true, color: THEME.secondary
  });
  slide.addText(`✓ ${challenge.solution}`, {
    x: 4.6, y: yy + 0.1, w: 4.7, h: 0.5,
    fontSize: 11, color: THEME.success
  });
  yy += 0.85;
});

// Slide 11: Future Roadmap
slide = pres.addSlide();
slide.background = { color: THEME.dark };
slide.addText("Development Roadmap", {
  x: 0.5, y: 0.5, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: "FFFFFF"
});

const roadmap = [
  { phase: "Phase 1", items: "Core checklist system, offline storage, photo capture" },
  { phase: "Phase 2", items: "Sync engine, conflict resolution, notification system" },
  { phase: "Phase 3", items: "Approval workflows, multi-user support, role-based access" },
  { phase: "Phase 4", items: "Analytics dashboard, reporting, API integrations" }
];

yy = 1.3;
roadmap.forEach((phase) => {
  slide.addShape(pres.ShapeType.roundRect, {
    x: 0.5, y: yy, w: 9, h: 0.7,
    fill: { color: THEME.accent },
    line: { width: 0 }
  });
  slide.addText(phase.phase, {
    x: 0.7, y: yy + 0.1, w: 2.0, h: 0.5,
    fontSize: 11, bold: true, color: THEME.dark
  });
  slide.addText(phase.items, {
    x: 2.9, y: yy + 0.1, w: 6.4, h: 0.5,
    fontSize: 11, color: THEME.dark
  });
  yy += 0.8;
});

// Slide 12: Conclusion
slide = pres.addSlide();
slide.background = { color: THEME.primary };
slide.addText("Q-Pro: Building a Professional App", {
  x: 0.5, y: 1.2, w: 9, h: 0.6,
  fontSize: 40, bold: true, color: "FFFFFF"
});

slide.addText("Why This Architecture Matters:", {
  x: 0.5, y: 2.0, w: 9, h: 0.4,
  fontSize: 16, bold: true, color: THEME.accent
});

slide.addText("✓ Offline-first approach ensures app works anywhere\n✓ Robust sync handles poor network conditions\n✓ Smart conflict resolution prevents data loss\n✓ Scalable architecture supports growth\n✓ Real-world problem solving for construction industry", {
  x: 0.7, y: 2.5, w: 8.6, h: 1.8,
  fontSize: 13, color: "FFFFFF", valign: "top"
});

pres.writeFile({ fileName: "Q_Pro_Application_Design.pptx" });
console.log("✅ Q-Pro Presentation created!");
