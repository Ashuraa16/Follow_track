(function (global, factory) {
  const api = factory();
  if (typeof module === "object" && module.exports) module.exports = api;
  if (global) global.FollowTrackModuleStatus = api;
})(typeof window === "undefined" ? null : window, function () {
  "use strict";

  function isReviewed(item) {
    return !!item && (
      item.review === true
      || item.reviewedAt != null && item.reviewedAt !== ""
      || String(item.mastery || "").toLowerCase() === "review"
      || String(item.state || "").toLowerCase() === "review"
    );
  }

  function isComplete(item) {
    return !!item && (
      item.completed === true
      || item.completedAt != null && item.completedAt !== ""
      || ["completed", "practised"].includes(String(item.state || "").toLowerCase())
      || isReviewed(item)
    );
  }

  function categoryItems(module, keys) {
    for (const key of keys) {
      if (Array.isArray(module && module[key])) return module[key];
    }
    return [];
  }

  function aggregateModuleProgress(modules) {
    const list = Array.isArray(modules) ? modules : [];
    return list.map((module, index) => {
      const topics = categoryItems(module, ["topics"]);
      const interviewQuestions = categoryItems(module, ["interviewQuestions", "questions", "challenges"]);
      const practicalTasks = categoryItems(module, ["practicalTasks", "tasks"]);
      const completedTopics = topics.filter(isComplete).length;
      const completedInterviewQuestions = interviewQuestions.filter(isComplete).length;
      const completedPracticalTasks = practicalTasks.filter(isComplete).length;
      const topicReviews = topics.filter(isReviewed).length;
      const interviewReviews = interviewQuestions.filter(isReviewed).length;
      const practicalReviews = practicalTasks.filter(isReviewed).length;
      const totalTopics = topics.length;
      const totalItems = totalTopics + interviewQuestions.length + practicalTasks.length;
      const completedItems = completedTopics + completedInterviewQuestions + completedPracticalTasks;
      const reviewInfo = {
        total: topicReviews + interviewReviews + practicalReviews,
        learning_topics: topicReviews,
        interview_questions: interviewReviews,
        practical_tasks: practicalReviews
      };
      return {
        module_id: module && (module.module_id ?? module.id) || null,
        module_title: module && (module.module_title ?? module.title) || "",
        module_position: module && Number.isFinite(Number(module.position)) ? Number(module.position) : index + 1,
        total_topics: totalTopics,
        completed_topics: completedTopics,
        total_interview_questions: interviewQuestions.length,
        completed_interview_questions: completedInterviewQuestions,
        total_practical_tasks: practicalTasks.length,
        completed_practical_tasks: completedPracticalTasks,
        total_required_items: totalItems,
        completed_required_items: completedItems,
        module_completed: totalItems > 0 && completedItems === totalItems,
        module_progress: totalItems ? Math.min(100, Math.round((completedItems * 100) / totalItems)) : 0,
        review_info: reviewInfo
      };
    });
  }

  function resolveModuleStatuses(modules, options) {
    const list = Array.isArray(modules) ? modules : [];
    const opts = options && typeof options === "object" ? options : {};
    const summaries = aggregateModuleProgress(list);
    const resolved = list.map((module, index) => {
      const summary = summaries[index];
      return {
        ...module,
        ...summary,
        baseState: summary.module_completed ? "done" : "up",
        reviewCount: summary.review_info.total,
        percent: summary.module_progress
      };
    });

    let currentIndex = resolved.findIndex((module) =>
      (module.module_id === opts.currentModuleId || module.id === opts.currentModuleId)
      && module.baseState !== "done"
      && module.module_progress > 0
    );
    if (currentIndex < 0) currentIndex = resolved.findIndex((module) =>
      module.baseState !== "done" && module.module_progress > 0
    );
    const nextIndex = resolved.findIndex((module, index) =>
      module.baseState !== "done" && index > currentIndex
    );
    const firstIncompleteIndex = resolved.findIndex((module) => module.baseState !== "done");
    const upNextIndex = currentIndex >= 0 ? nextIndex : firstIncompleteIndex;

    return resolved.map((module, index) => ({
      ...module,
      displayState: module.baseState === "done" ? "done"
        : index === currentIndex ? "cur"
        : index === upNextIndex ? "up"
        : "pending"
    }));
  }

  return Object.freeze({ isComplete, isReviewed, aggregateModuleProgress, resolveModuleStatuses });
});
