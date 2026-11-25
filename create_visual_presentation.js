const PptxGenJS = require('pptxgenjs');
const fs = require('fs');

const pres = new PptxGenJS();
pres.layout = 'LAYOUT_16x9';

const THEME = {
  primary: "065A82",
  secondary: "F96167",
  accent: "F9E795",
  dark: "1E2761",
  light: "F5F5F5",
  text: "2C3E50",
  success: "27AE60"
};

// Helper to check if file exists
function fileExists(path) {
  return fs.existsSync(path);
}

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
slide.addText("Real App Interface & User Experience", {
  x: 0.5, y: 3.8, w: 9, h: 0.5,
  fontSize: 18, color: "FFFFFF", italic: true, align: "left"
});

// Slide 2: Creating New Inspection
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Step 1: Create New Inspection", {
  x: 0.5, y: 0.3, w: 9, h: 0.5,
  fontSize: 28, bold: true, color: THEME.primary
});

const imgPath1 = "/tmp/whatsapp_images/WhatsApp Image 2026-11-11 at 2.22.35 PM.jpeg";
if (fileExists(imgPath1)) {
  slide.addImage({
    path: imgPath1,
    x: 5.2, y: 1.0, w: 4.3, h: 4.0
  });
}

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.2, w: 4.5, h: 3.6,
  fill: { color: THEME.light },
  line: { color: THEME.primary, width: 2 }
});

slide.addText("Creating an Inspection:", {
  x: 0.7, y: 1.4, w: 4.1, h: 0.4,
  fontSize: 12, bold: true, color: THEME.primary
});

const steps = [
  "✓ Select Project (Excellencia Height)",
  "✓ Choose Type (Civil - Plaster)",
  "✓ Name the Inspection",
  "✓ Set Location & Details",
  "✓ Start Checklist"
];

let yy = 1.95;
steps.forEach((step) => {
  slide.addText(step, {
    x: 0.8, y: yy, w: 4.0, h: 0.35,
    fontSize: 10, color: THEME.text
  });
  yy += 0.4;
});

// Slide 3: Drawing Tab / Documentation
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Step 2: Add Documentation & Drawings", {
  x: 0.5, y: 0.3, w: 9, h: 0.5,
  fontSize: 28, bold: true, color: THEME.primary
});

const imgPath2 = "/tmp/whatsapp_images/WhatsApp Image 2026-11-11 at 2.23.21 PM.jpeg";
if (fileExists(imgPath2)) {
  slide.addImage({
    path: imgPath2,
    x: 5.2, y: 1.0, w: 4.3, h: 4.0
  });
}

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.2, w: 4.5, h: 3.6,
  fill: { color: THEME.light },
  line: { color: THEME.secondary, width: 2 }
});

slide.addText("Documentation Tabs:", {
  x: 0.7, y: 1.4, w: 4.1, h: 0.4,
  fontSize: 12, bold: true, color: THEME.secondary
});

const docs = [
  "📋 Witness Tab",
  "📐 Drawing Tab",
  "✅ Checklist Tab",
  "",
  "Add drawing images",
  "Capture location photos",
  "Document quality work"
];

yy = 1.95;
docs.forEach((doc) => {
  slide.addText(doc, {
    x: 0.8, y: yy, w: 4.0, h: 0.3,
    fontSize: 10, color: THEME.text
  });
  yy += 0.35;
});

// Slide 4: Checklist Questions
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Step 3: Multi-Stage Checklist Questions", {
  x: 0.5, y: 0.3, w: 9, h: 0.5,
  fontSize: 28, bold: true, color: THEME.primary
});

const imgPath3 = "/tmp/whatsapp_images/WhatsApp Image 2026-11-11 at 2.24.30 PM.jpeg";
if (fileExists(imgPath3)) {
  slide.addImage({
    path: imgPath3,
    x: 5.2, y: 1.0, w: 4.3, h: 4.0
  });
}

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.2, w: 4.5, h: 3.6,
  fill: { color: THEME.light },
  line: { color: THEME.accent, width: 2 }
});

slide.addText("Checklist Format:", {
  x: 0.7, y: 1.4, w: 4.1, h: 0.4,
  fontSize: 12, bold: true, color: THEME.accent
});

const questions = [
  "Question number & progress",
  "Multi-line question text",
  "Answer options:",
  "  • Yes",
  "  • No",
  "  • Skip",
  "Photo capture button",
  "Remarks field"
];

yy = 1.95;
questions.forEach((q) => {
  slide.addText(q, {
    x: 0.8, y: yy, w: 4.0, h: 0.3,
    fontSize: 10, color: THEME.text
  });
  yy += 0.35;
});

// Slide 5: Answer Dialog
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Step 4: Answer Questions with Evidence", {
  x: 0.5, y: 0.3, w: 9, h: 0.5,
  fontSize: 28, bold: true, color: THEME.primary
});

const imgPath4 = "/tmp/whatsapp_images/WhatsApp Image 2026-11-11 at 2.24.49 PM.jpeg";
if (fileExists(imgPath4)) {
  slide.addImage({
    path: imgPath4,
    x: 5.2, y: 1.0, w: 4.3, h: 4.0
  });
}

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.2, w: 4.5, h: 3.6,
  fill: { color: THEME.light },
  line: { color: THEME.primary, width: 2 }
});

slide.addText("Question Response Dialog:", {
  x: 0.7, y: 1.4, w: 4.1, h: 0.4,
  fontSize: 12, bold: true, color: THEME.primary
});

const responses = [
  "Large Yes/No buttons",
  "Skip option available",
  "Comment button (💬)",
  "Camera button (📸)",
  "Save button at bottom",
  "",
  "Captures evidence",
  "Records timestamp"
];

yy = 1.95;
responses.forEach((resp) => {
  slide.addText(resp, {
    x: 0.8, y: yy, w: 4.0, h: 0.3,
    fontSize: 10, color: THEME.text
  });
  yy += 0.35;
});

// Slide 6: Remarks & Comments
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Step 5: Add Remarks & Annotations", {
  x: 0.5, y: 0.3, w: 9, h: 0.5,
  fontSize: 28, bold: true, color: THEME.primary
});

const imgPath5 = "/tmp/whatsapp_images/WhatsApp Image 2026-11-11 at 2.25.44 PM.jpeg";
if (fileExists(imgPath5)) {
  slide.addImage({
    path: imgPath5,
    x: 5.2, y: 1.0, w: 4.3, h: 4.0
  });
}

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.2, w: 4.5, h: 3.6,
  fill: { color: THEME.light },
  line: { color: THEME.secondary, width: 2 }
});

slide.addText("Remarks Dialog:", {
  x: 0.7, y: 1.4, w: 4.1, h: 0.4,
  fontSize: 12, bold: true, color: THEME.secondary
});

const remarks = [
  "Options:",
  "  • Not applicable",
  "  • Not in scope",
  "",
  "Free text input",
  "Example: '1:4 cement'",
  "",
  "Save remarks",
  "Track context"
];

yy = 1.95;
remarks.forEach((remark) => {
  slide.addText(remark, {
    x: 0.8, y: yy, w: 4.0, h: 0.3,
    fontSize: 10, color: THEME.text
  });
  yy += 0.35;
});

// Slide 7: Pass/Fail Result
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Step 6: Inspection Result - PASS/FAIL", {
  x: 0.5, y: 0.3, w: 9, h: 0.5,
  fontSize: 28, bold: true, color: THEME.primary
});

const imgPath6 = "/tmp/whatsapp_images/WhatsApp Image 2026-11-11 at 2.31.56 PM.jpeg";
if (fileExists(imgPath6)) {
  slide.addImage({
    path: imgPath6,
    x: 5.2, y: 1.0, w: 4.3, h: 4.0
  });
}

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.2, w: 4.5, h: 3.6,
  fill: { color: THEME.light },
  line: { color: THEME.success, width: 2 }
});

slide.addText("Result Screen Shows:", {
  x: 0.7, y: 1.4, w: 4.1, h: 0.4,
  fontSize: 12, bold: true, color: THEME.success
});

const results = [
  "✅ Answered count (9/9)",
  "📸 Photos count (1)",
  "Question review with status",
  "PASS/FAIL badge",
  "",
  "Pass/Fail buttons",
  "Next steps after approval",
  "Sync in progress indicator"
];

yy = 1.95;
results.forEach((result) => {
  slide.addText(result, {
    x: 0.8, y: yy, w: 4.0, h: 0.3,
    fontSize: 10, color: THEME.text
  });
  yy += 0.35;
});

// Slide 8: Approval Workflow
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Step 7: Send for Approval", {
  x: 0.5, y: 0.3, w: 9, h: 0.5,
  fontSize: 28, bold: true, color: THEME.primary
});

const imgPath7 = "/tmp/whatsapp_images/WhatsApp Image 2026-11-11 at 2.36.42 PM.jpeg";
if (fileExists(imgPath7)) {
  slide.addImage({
    path: imgPath7,
    x: 5.2, y: 1.0, w: 4.3, h: 4.0
  });
}

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.2, w: 4.5, h: 3.6,
  fill: { color: THEME.light },
  line: { color: THEME.secondary, width: 2 }
});

slide.addText("Approval Form:", {
  x: 0.7, y: 1.4, w: 4.1, h: 0.4,
  fontSize: 12, bold: true, color: THEME.secondary
});

const approval = [
  "Select Agency",
  "Notify stakeholders",
  "Set due date",
  "Set reminder time",
  "",
  "Confirmation dialog",
  "Back/Done buttons",
  "Real-time notifications"
];

yy = 1.95;
approval.forEach((app) => {
  slide.addText(app, {
    x: 0.8, y: yy, w: 4.0, h: 0.3,
    fontSize: 10, color: THEME.text
  });
  yy += 0.35;
});

// Slide 9: Dashboard - Available Inspections
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("User Dashboard - Inspection List", {
  x: 0.5, y: 0.3, w: 9, h: 0.5,
  fontSize: 28, bold: true, color: THEME.primary
});

const imgPath8 = "/tmp/whatsapp_images/WhatsApp Image 2026-11-11 at 2.38.09 PM.jpeg";
if (fileExists(imgPath8)) {
  slide.addImage({
    path: imgPath8,
    x: 5.2, y: 1.0, w: 4.3, h: 4.0
  });
}

slide.addShape(pres.ShapeType.roundRect, {
  x: 0.5, y: 1.2, w: 4.5, h: 3.6,
  fill: { color: THEME.light },
  line: { color: THEME.primary, width: 2 }
});

slide.addText("Dashboard Features:", {
  x: 0.7, y: 1.4, w: 4.1, h: 0.4,
  fontSize: 12, bold: true, color: THEME.primary
});

const dashboard = [
  "Project dropdown selector",
  "Add button (create new)",
  "Search functionality",
  "Filter options",
  "",
  "Inspection cards with:",
  "  • Status badges",
  "  • Project details",
  "  • Date & inspector"
];

yy = 1.95;
dashboard.forEach((item) => {
  slide.addText(item, {
    x: 0.8, y: yy, w: 4.0, h: 0.3,
    fontSize: 10, color: THEME.text
  });
  yy += 0.35;
});

// Slide 10: Technical Summary
slide = pres.addSlide();
slide.background = { color: THEME.primary };
slide.addText("How Q-Pro Works: Technical Architecture", {
  x: 0.5, y: 0.5, w: 9, h: 0.6,
  fontSize: 32, bold: true, color: "FFFFFF"
});

const features = [
  "📱 Flutter mobile app with offline-first approach",
  "💾 Local SQLite database for all data storage",
  "🔄 Intelligent sync engine with conflict resolution",
  "☁️ Cloud backend (REST API + PostgreSQL)",
  "📸 Photo compression & S3 cloud storage",
  "🔔 Real-time notifications & approvals",
  "📊 Analytics & reporting dashboard"
];

yy = 1.3;
features.forEach((feat) => {
  slide.addText(feat, {
    x: 0.8, y: yy, w: 8.4, h: 0.35,
    fontSize: 12, color: "FFFFFF"
  });
  yy += 0.5;
});

// Slide 11: Key Benefits
slide = pres.addSlide();
slide.background = { color: "FFFFFF" };
slide.addText("Why This App Works for Construction", {
  x: 0.5, y: 0.4, w: 9, h: 0.6,
  fontSize: 36, bold: true, color: THEME.primary
});

const benefits = [
  { icon: "🌐", title: "Works Anywhere", desc: "Full offline capability - no WiFi needed on site" },
  { icon: "📸", title: "Visual Evidence", desc: "Photo capture with geolocation stamping" },
  { icon: "✅", title: "Smart Validation", desc: "Real-time pass/fail logic with safety checks" },
  { icon: "👥", title: "Multi-User", desc: "Inspector, agency, and approver workflows" },
  { icon: "📊", title: "Data Driven", desc: "Analytics & reports for quality insights" }
];

let xx = 0.5;
let yyOffset = 1.3;
benefits.forEach((benefit, idx) => {
  if (idx === 3) {
    xx = 0.5;
    yyOffset += 1.8;
  }

  slide.addShape(pres.ShapeType.roundRect, {
    x: xx, y: yyOffset, w: 4.3, h: 1.6,
    fill: { color: THEME.light },
    line: { color: THEME.primary, width: 1 }
  });
  slide.addText(benefit.icon, {
    x: xx + 0.3, y: yyOffset + 0.15, w: 0.6, h: 0.4,
    fontSize: 24
  });
  slide.addText(benefit.title, {
    x: xx + 1.0, y: yyOffset + 0.15, w: 3.0, h: 0.35,
    fontSize: 11, bold: true, color: THEME.primary
  });
  slide.addText(benefit.desc, {
    x: xx + 0.3, y: yyOffset + 0.7, w: 3.7, h: 0.8,
    fontSize: 9, color: THEME.text, valign: "top"
  });

  xx += 4.5;
});

// Slide 12: Conclusion
slide = pres.addSlide();
slide.background = { color: THEME.dark };
slide.addText("Q-Pro: Professional Grade App", {
  x: 0.5, y: 1.2, w: 9, h: 0.6,
  fontSize: 40, bold: true, color: "FFFFFF"
});

slide.addText("Built with Real-World Considerations:", {
  x: 0.5, y: 2.0, w: 9, h: 0.4,
  fontSize: 16, bold: true, color: THEME.accent
});

slide.addText("✓ Offline-first for unreliable networks\n✓ Robust sync for data consistency\n✓ Visual UI for field workers\n✓ Multi-stage approval for quality assurance\n✓ Complete photo documentation\n✓ Real-time notifications\n✓ Professional analytics & reporting", {
  x: 0.7, y: 2.5, w: 8.6, h: 2.2,
  fontSize: 12, color: "FFFFFF", valign: "top"
});

pres.writeFile({ fileName: "Q_Pro_Visual_Presentation.pptx" });
console.log("✅ Visual presentation created with real UI screenshots!");
