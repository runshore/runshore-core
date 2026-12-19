/*
 * AI-generated refactor.
 * Extracted from App.jsx.
 * Owns refresh operations.
 */

export default function useRefresh({
  refresh,
}) {
  const handleRefreshClick = () => {
    refresh(false);
  };

  return {
    handleRefreshClick,
  };
}
