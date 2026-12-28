Rails.application.routes.draw do
  resource :session, only: %i[new create destroy]
  resources :drinks, except: %i[show destroy]

  resources :clients, except: %i[show destroy] do
    member do
      patch :suspend
      patch :reinstate
    end
    resources :payments, only: %i[new create]
  end

  namespace :external do
    resources :client, param: :access_uuid, only: %i[show] do
      resources :monthly_reports, only: %i[show]
    end
    resources :settlement_tracking, only: %i[show], param: :token
  end

  namespace :api do
    namespace :v1 do
      get "ping", to: "ping#show"
      get "inventory", to: "inventory#show"
      resources :drinks, only: %i[index create update]
      resources :payments, only: %i[index]

      resources :clients, only: %i[index create update] do
        member do
          post :suspend
          post :reinstate
        end
        resources :payments, only: %i[create]
      end

      resources :settlement_prices, only: %i[index create update] do
        post :deactivate, on: :member
      end

      resources :orders, only: %i[index create update] do
        get :invoice, on: :member
        resources :positions, controller: "order_positions", only: %i[create]
      end

      resources :monthly_reports, only: %i[index create update] do
        member do
          get :image
          post :complete
          post :reopen
          post :complete_settlements
          post :schedule_settlement_emails
        end
      end

      resources :settlements, only: %i[index show create update destroy] do
        member do
          post :complete
          post :reopen
          post :send_email
          post :retry_email
        end

        resources :positions, controller: "settlement_positions", only: %i[create]
      end

      # One id per path: a command of bin/kiosk-api takes one argument
      resources :order_positions, only: %i[update]
      resources :settlement_positions, only: %i[update destroy]
    end
  end

  resources :payments, only: %i[index]

  resources :orders, except: %i[show destroy] do
    resources :positions, controller: "order_positions", only: %i[create edit update]
  end

  resources :monthly_reports, except: %i[show destroy] do
    member do
      patch :complete
      patch :reopen
      patch :complete_settlements
      patch :schedule_settlement_emails
    end
  end

  resources :settlements, except: %i[show] do
    collection do
      get "filtered/:client_id", to: "settlements#filtered", as: :filtered
    end

    member do
      patch :complete
      patch :reopen
      patch :schedule_email
      patch :retry_email
    end

    resources :positions, controller: "settlement_positions", only: %i[create edit update destroy]
  end

  resources :settlement_prices, except: %i[show destroy] do
    patch :deactivate, on: :member
  end

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  root "inventory#show"
end
