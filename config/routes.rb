Rails.application.routes.draw do
  root "editor#show"
  get "admin" => "admin#show", as: :admin
  get "admin/jobs" => "admin#jobs", as: :admin_jobs
  constraints ->(request) { request.local? } do
    mount Sidekiq::Web, at: "/admin/sidekiq", as: :admin_sidekiq
  end
  get "manifest" => "pwa#manifest", as: :pwa_manifest
  get "service-worker" => "pwa#service_worker", as: :pwa_service_worker
  get "offline" => "pwa#offline", as: :pwa_offline
  get "favicon.ico", to: redirect("/icons/mesa-ocr-192.png")

  namespace :api, defaults: { format: :json } do
    get :health, to: "status#health"
    get :options, to: "status#options"
    get "imports/:id", to: "projects#import_status", constraints: { id: /[1-9]\d*/ }

    resources :projects, only: %i[index show create], constraints: { id: /[a-f0-9]{64}/ } do
      delete :destroy_many, on: :collection, path: ""
      post :detect, on: :member, to: "detections#create"
      post :queue, on: :member, to: "detections#update"
      post :export, on: :member, to: "exports#create"
      get "exports/:export_id/download", on: :member, to: "exports#show",
        as: :download_export, constraints: { export_id: /[1-9]\d*/ }
      resources :ocr_tasks, path: "jobs", only: :show, constraints: { id: /[1-9]\d*/ }

      resources :pages, only: :show, constraints: { id: /[1-9]\d*/ } do
        put :approve_all, on: :collection
        get :image, on: :member
        put :layout, on: :member
        put :review, on: :member
        put :text, on: :member
        post :recognize, on: :member
      end
    end
  end
end
