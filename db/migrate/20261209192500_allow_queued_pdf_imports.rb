class AllowQueuedPdfImports < ActiveRecord::Migration[8.1]
  def change
    change_column_null :ocr_tasks, :project_id, true
  end
end
